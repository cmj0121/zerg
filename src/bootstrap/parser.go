// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import "strings"

// File is one file of a program.
type File struct {
	Path      string
	Module    string           // its name, or empty for the main file
	Imports   []string         // the paths of the modules it imports, as the source has them
	Constants map[string]*Expr // the value of each one, by its name
	Functions []*Function
}

// Function is one function of a file.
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
//	:=, =    Name and Value
//	[        Name, Index and Value
//	call     Value, a call
//	if       Value, Body and Else
//	for      Value and Body
//	return   Value, nil when it has none
type Stmt struct {
	Kind  string
	Line  int
	Name  Token
	Index *Expr
	Value *Expr
	Body  []*Stmt
	Else  []*Stmt
}

// Expr is one expression. Token is its operator, or its only token; for a call it is the
// name of the function, and for an item of a list its '['. For a field of a value it is the '.', and
// Args has the value and the name of the field. Module is what comes before the '.' of a name, or empty.
type Expr struct {
	Call   bool
	Module string
	Token  Token
	Args   []*Expr
}

// Parse reads the tokens of a whole file. Each method of the parser is the rule of GRAMMAR
// with the same name, without the forms that src/compiler does not use, and the next token
// alone decides what it does. It panics with an *Error at the first token that does not fit.
func Parse(tokens []Token) *File {
	p := &parser{tokens}
	return p.program()
}

type parser struct{ tokens []Token }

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
		p.refuse()
	}
	return p.next()
}

func (p *parser) refuse() {
	panic(&Error{p.tokens[0].Line, p.tokens[0].Text})
}

func (p *parser) program() *File {
	f := &File{Constants: map[string]*Expr{}}
	p.expect("NEWLINE") // after the comments that start the file
	for p.take("import") {
		f.Imports = append(f.Imports, strings.Trim(p.expect("STR").Text, `"`))
		p.expect("NEWLINE")
	}
	for !p.at("EOF") {
		p.take("pub") // zerg checks that no other file uses a definition without it
		if p.take("const") {
			name := p.expect("NAME").Text
			p.expect(":=")
			f.Constants[name] = p.expr()
		} else {
			f.Functions = append(f.Functions, p.function())
		}
		p.expect("NEWLINE")
	}
	return f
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
		t := p.typ()
		f.Return = &t
	}
	f.Body = p.block()
	return f
}

func (p *parser) param() Param {
	name := p.expect("NAME")
	p.expect(":")
	return Param{name, p.typ()}
}

// typ reads a type. The only list of src/compiler is a list[byte], so list alone stands for it.
func (p *parser) typ() Token {
	t := p.expect("NAME")
	if p.take("[") {
		p.expect("NAME")
		p.expect("]")
	}
	return t
}

func (p *parser) block() []*Stmt {
	var body []*Stmt
	p.expect("{")
	p.expect("NEWLINE")
	for !p.take("}") {
		body = append(body, p.stmt())
		p.expect("NEWLINE")
	}
	return body
}

// branch reads an if, or an elif: that is an else with one if in it.
func (p *parser) branch(s *Stmt) {
	p.next()
	s.Value = p.expr()
	s.Body = p.block()
	if p.at("elif") {
		nested := &Stmt{Kind: "if", Line: p.tokens[0].Line}
		p.branch(nested)
		s.Else = []*Stmt{nested}
	} else if p.take("else") {
		s.Else = p.block()
	}
}

// cases reads the cases of a match on the name value, up to its '}': the first is an if, and its else has the others.
func (p *parser) cases(s *Stmt, value Token) {
	s.Kind = "if"
	s.Value = p.fits(value)
	s.Body = p.caseBody()
	if p.take("}") {
		return
	}
	if p.at("NAME") && p.tokens[0].Text == "_" {
		p.next()
		s.Else = p.caseBody()
		p.expect("}")
		return
	}
	nested := &Stmt{Line: p.tokens[0].Line}
	p.cases(nested, value)
	s.Else = []*Stmt{nested}
}

// fits reads the values of a case as the condition that value is one of them.
func (p *parser) fits(value Token) *Expr {
	equal := func() *Expr {
		return &Expr{Token: Token{"==", "==", value.Line}, Args: []*Expr{{Token: value}, p.operand()}}
	}
	left := equal()
	for p.at("|") {
		line := p.next().Line
		left = &Expr{Token: Token{"or", "or", line}, Args: []*Expr{left, equal()}}
	}
	return left
}

func (p *parser) caseBody() []*Stmt {
	var body []*Stmt
	p.expect("=>")
	if p.at("{") {
		body = p.block()
	} else {
		body = append(body, p.stmt())
	}
	p.expect("NEWLINE")
	return body
}

func (p *parser) stmt() *Stmt {
	s := &Stmt{Kind: p.tokens[0].Kind, Line: p.tokens[0].Line}
	switch s.Kind {
	case "mut":
		// zerg checks that only a mut is assigned to, so nothing here needs to know.
		p.next()
		s.Name = p.expect("NAME")
		s.Kind = p.expect(":=").Kind
		s.Value = p.expr()
	case "NAME":
		s.Name = p.next()
		if p.at("[") {
			s.Kind = p.next().Kind
			s.Index = p.expr()
			p.expect("]")
			p.expect("=")
			s.Value = p.expr()
		} else if p.at(":=", "=") {
			s.Kind = p.next().Kind
			s.Value = p.expr()
		} else {
			s.Kind = "call"
			s.Value = p.named(s.Name)
		}
	case "if":
		p.branch(s)
	case "match":
		p.next()
		value := p.expect("NAME")
		p.expect("{")
		p.expect("NEWLINE")
		p.cases(s, value)
	case "for":
		p.next()
		s.Value = p.expr()
		s.Body = p.block()
	case "print":
		p.next()
		s.Value = p.expr()
	case "return":
		p.next()
		if !p.at("NEWLINE", "if") {
			s.Value = p.expr()
		}
		if p.take("if") {
			return &Stmt{Kind: "if", Line: s.Line, Value: p.expr(), Body: []*Stmt{s}}
		}
	default:
		p.refuse()
	}
	return s
}

func (p *parser) expr() *Expr { return p.binary(p.andExpr, "or") }

// binary reads operands joined by operators, grouped from the left.
func (p *parser) binary(operand func() *Expr, operators ...string) *Expr {
	left := operand()
	for p.at(operators...) {
		op := p.next()
		left = &Expr{Token: op, Args: []*Expr{left, operand()}}
	}
	return left
}

func (p *parser) andExpr() *Expr { return p.binary(p.notExpr, "and") }

func (p *parser) notExpr() *Expr {
	if p.at("not") {
		op := p.next()
		return &Expr{Token: op, Args: []*Expr{p.compareExpr()}}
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

func (p *parser) addExpr() *Expr { return p.binary(p.mulExpr, "+", "-") }

func (p *parser) mulExpr() *Expr { return p.binary(p.primaryExpr, "*", "//", "%") }

func (p *parser) primaryExpr() *Expr {
	x := p.operand()
	for p.at("[", ".") {
		if p.at("[") {
			x = &Expr{Token: p.next(), Args: []*Expr{x, p.expr()}}
			p.expect("]")
			continue
		}
		dot, field := p.next(), &Expr{Token: p.expect("NAME")}
		if p.at("(") {
			field.Call, field.Args = true, p.callArgs()
		}
		x = &Expr{Token: dot, Args: []*Expr{x, field}}
	}
	return x
}

func (p *parser) operand() *Expr {
	switch {
	case p.at("INT", "STR", "true", "false"):
		return &Expr{Token: p.next()}
	case p.at("NAME"):
		return p.named(p.next())
	case p.take("("):
		e := p.expr()
		p.expect(")")
		return e
	}
	p.refuse()
	return nil
}

// named reads the rest of a name or a call, after its first name.
func (p *parser) named(name Token) *Expr {
	x := &Expr{Token: name}
	if p.take(".") {
		x.Module, x.Token = name.Text, p.expect("NAME")
	}
	if p.at("(") {
		x.Call, x.Args = true, p.callArgs()
	}
	return x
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
