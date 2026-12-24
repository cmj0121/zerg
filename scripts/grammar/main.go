// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

// Command grammar proves that the file GRAMMAR is complete and has only one reading. It looks
// at the rules alone, and knows nothing about any compiler.
package main

import (
	"errors"
	"fmt"
	"os"
	"regexp"
	"regexp/syntax"
	"sort"
	"strings"
)

func main() {
	if len(os.Args) != 2 {
		fmt.Fprintln(os.Stderr, "usage: grammar <GRAMMAR>")
		os.Exit(2)
	}
	text, err := os.ReadFile(os.Args[1])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	problems := check(string(text))
	for _, problem := range problems {
		fmt.Fprintf(os.Stderr, "%s: %s\n", os.Args[1], problem)
	}
	if len(problems) > 0 {
		os.Exit(1)
	}
	fmt.Printf("%s: every rule is defined and used, and every program has one reading\n", os.Args[1])
}

// check returns everything that is wrong with a grammar.
func check(text string) []string {
	g, err := loadGrammar(text)
	if err != nil {
		return []string{err.Error()}
	}
	_, conflicts := g.table()
	problems := append(append(g.unused(), g.tokenClashes()...), conflicts...)
	return append(append(problems, g.endless()...), g.leftRecursion()...)
}

// grammar is GRAMMAR with every '?', '*' and group of the syntax turned into a rule of its
// own, named rule#n. A rule is a list of alternatives, and an alternative a list of symbols.
type grammar struct {
	rules    map[string][][]string
	tokens   map[string]*regexp.Regexp
	programs map[string]*syntax.Prog // the same tokens, compiled to look inside
}

type choice struct{ rule, token string }

var (
	syntaxPart = regexp.MustCompile(`'[^']+'|[A-Za-z_]+|\S`)
	tokenPart  = regexp.MustCompile(`'[^']+'|\[(?:\\.|[^\]\\])*\]|\S`)
)

func loadGrammar(text string) (*grammar, error) {
	g := &grammar{map[string][][]string{}, map[string]*regexp.Regexp{}, map[string]*syntax.Prog{}}
	for i, line := range strings.Split(text, "\n") {
		if line == "" || line[0] == '#' {
			continue
		}
		name, body, ok := strings.Cut(line, "::=")
		name = strings.TrimSpace(name)
		if !ok || name == "" {
			return nil, fmt.Errorf("line %d is not a rule", i+1)
		}
		if _, twice := g.rules[name]; twice || g.tokens[name] != nil {
			return nil, fmt.Errorf("%s is defined twice", name)
		}
		if name == strings.ToUpper(name) {
			pattern := "^(?:"
			for _, part := range tokenPart.FindAllString(body, -1) {
				switch {
				case part[0] == '\'':
					pattern += "(?:" + regexp.QuoteMeta(part[1:len(part)-1]) + ")"
				case part == "(":
					pattern += "(?:"
				case part[0] == '[' || strings.Contains(")|?*", part):
					pattern += part
				default:
					return nil, fmt.Errorf("%s: unexpected %s", name, part)
				}
			}
			re, err := regexp.Compile(pattern + ")")
			if err != nil {
				return nil, fmt.Errorf("%s: %w", name, err)
			}
			re.Longest()
			parsed, err := syntax.Parse(pattern+")", syntax.Perl)
			if err != nil {
				return nil, fmt.Errorf("%s: %w", name, err)
			}
			if g.programs[name], err = syntax.Compile(parsed.Simplify()); err != nil {
				return nil, fmt.Errorf("%s: %w", name, err)
			}
			g.tokens[name] = re
			continue
		}
		l := &loader{g: g, name: name, parts: syntaxPart.FindAllString(body, -1)}
		alternatives, err := l.alternatives()
		if err == nil && len(l.parts) > 0 {
			err = fmt.Errorf("unexpected %s", l.parts[0])
		}
		if err != nil {
			return nil, fmt.Errorf("%s: %w", name, err)
		}
		g.rules[name] = alternatives
	}
	for rule, alternatives := range g.rules {
		for _, alternative := range alternatives {
			for _, s := range alternative {
				if s[0] != '\'' && s != "EOF" && g.rules[s] == nil && g.tokens[s] == nil {
					return nil, fmt.Errorf("%s uses %s, which is not defined", rule, s)
				}
			}
		}
	}
	return g, nil
}

type loader struct {
	g     *grammar
	name  string
	parts []string
	count int
}

// loader reads the right-hand side of one syntax rule.
func (l *loader) at(s string) bool { return len(l.parts) > 0 && l.parts[0] == s }

func (l *loader) fresh() string {
	l.count++
	return fmt.Sprintf("%s#%d", l.name, l.count)
}

func (l *loader) alternatives() ([][]string, error) {
	var all [][]string
	for {
		var one []string
		for len(l.parts) > 0 && !l.at("|") && !l.at(")") {
			symbol := l.parts[0]
			l.parts = l.parts[1:]
			if symbol == "(" {
				inner, err := l.alternatives()
				if err != nil {
					return nil, err
				}
				if !l.at(")") {
					return nil, errors.New("a group is not closed")
				}
				l.parts = l.parts[1:]
				symbol = l.fresh()
				l.g.rules[symbol] = inner
			} else if symbol[0] != '\'' && !regexp.MustCompile(`^[A-Za-z_]+$`).MatchString(symbol) {
				return nil, fmt.Errorf("unexpected %s", symbol)
			}
			if l.at("?") {
				l.parts = l.parts[1:]
				name := l.fresh()
				l.g.rules[name] = [][]string{{symbol}, {}}
				symbol = name
			} else if l.at("*") {
				l.parts = l.parts[1:]
				name := l.fresh()
				l.g.rules[name] = [][]string{{symbol, name}, {}}
				symbol = name
			}
			one = append(one, symbol)
		}
		all = append(all, one)
		if !l.at("|") {
			return all, nil
		}
		l.parts = l.parts[1:]
	}
}

// table gives, for a rule and the next token, the one alternative to take. A conflict is a
// rule with two alternatives for the same token. A grammar without conflicts is LL(1), and
// an LL(1) grammar is never ambiguous.
func (g *grammar) table() (table map[choice]int, conflicts []string) {
	const empty = ""
	first, follow := map[string]map[string]bool{}, map[string]map[string]bool{}
	for rule := range g.rules {
		first[rule], follow[rule] = map[string]bool{}, map[string]bool{}
	}
	firstOf := func(symbols []string) map[string]bool {
		out := map[string]bool{}
		for _, s := range symbols {
			if g.rules[s] == nil {
				out[s] = true
				return out
			}
			for token := range first[s] {
				if token != empty {
					out[token] = true
				}
			}
			if !first[s][empty] {
				return out
			}
		}
		out[empty] = true
		return out
	}
	// starts is what can come next when rule is about to take alternative.
	starts := func(rule string, alternative []string) map[string]bool {
		out := firstOf(alternative)
		if out[empty] {
			delete(out, empty)
			for token := range follow[rule] {
				out[token] = true
			}
		}
		return out
	}
	add := func(to, from map[string]bool) (changed bool) {
		for token := range from {
			if !to[token] {
				to[token], changed = true, true
			}
		}
		return changed
	}
	for changed := true; changed; {
		changed = false
		for rule, alternatives := range g.rules {
			for _, alternative := range alternatives {
				changed = add(first[rule], firstOf(alternative)) || changed
			}
		}
	}
	for changed := true; changed; {
		changed = false
		for rule, alternatives := range g.rules {
			for _, alternative := range alternatives {
				for i, s := range alternative {
					if g.rules[s] != nil {
						changed = add(follow[s], starts(rule, alternative[i+1:])) || changed
					}
				}
			}
		}
	}

	table = map[choice]int{}
	for rule, alternatives := range g.rules {
		for i, alternative := range alternatives {
			for token := range starts(rule, alternative) {
				if _, taken := table[choice{rule, token}]; taken {
					conflicts = append(conflicts, fmt.Sprintf("%s has two readings at %s", rule, token))
				}
				table[choice{rule, token}] = i
			}
		}
	}
	sort.Strings(conflicts)
	return table, conflicts
}

// endless lists the rules that never end: every alternative needs the rule again, so no
// program can be read with them.
func (g *grammar) endless() []string {
	ends := map[string]bool{}
	for changed := true; changed; {
		changed = false
		for rule, alternatives := range g.rules {
			for _, alternative := range alternatives {
				if !ends[rule] && g.all(alternative, func(s string) bool { return g.rules[s] == nil || ends[s] }) {
					ends[rule], changed = true, true
				}
			}
		}
	}
	return g.named(func(rule string) bool { return !ends[rule] }, " never ends")
}

// leftRecursion lists the rules that can come back to themselves before they read a token. A
// parser that reads from the left never stops on them, even when the table has no conflict.
func (g *grammar) leftRecursion() []string {
	empty := map[string]bool{}
	for changed := true; changed; {
		changed = false
		for rule, alternatives := range g.rules {
			for _, alternative := range alternatives {
				if !empty[rule] && g.all(alternative, func(s string) bool { return empty[s] }) {
					empty[rule], changed = true, true
				}
			}
		}
	}
	// leads gives the rules that a rule can start with.
	leads := func(rule string) []string {
		var out []string
		for _, alternative := range g.rules[rule] {
			for _, s := range alternative {
				if g.rules[s] != nil {
					out = append(out, s)
				}
				if !empty[s] {
					break
				}
			}
		}
		return out
	}
	return g.named(func(rule string) bool {
		seen, todo := map[string]bool{}, leads(rule)
		for len(todo) > 0 {
			next := todo[0]
			todo = todo[1:]
			if next == rule {
				return true
			}
			if !seen[next] {
				seen[next] = true
				todo = append(todo, leads(next)...)
			}
		}
		return false
	}, " is left-recursive")
}

func (g *grammar) all(symbols []string, ok func(string) bool) bool {
	for _, s := range symbols {
		if !ok(s) {
			return false
		}
	}
	return true
}

// named lists the rules that a test picks, by the name GRAMMAR gives them: a rule made from a
// group is named after the rule it is in.
func (g *grammar) named(pick func(string) bool, why string) []string {
	seen := map[string]bool{}
	var out []string
	for rule := range g.rules {
		name, _, _ := strings.Cut(rule, "#")
		if pick(rule) && !seen[name] {
			seen[name] = true
			out = append(out, name+why)
		}
	}
	sort.Strings(out)
	return out
}

// unused lists the rules that no program can reach. SPACE and COMMENT are dropped between
// tokens, so no rule names them.
func (g *grammar) unused() []string {
	seen, todo := map[string]bool{"program": true, "SPACE": true, "COMMENT": true}, []string{"program"}
	for len(todo) > 0 {
		for _, alternative := range g.rules[todo[0]] {
			for _, s := range alternative {
				if !seen[s] {
					seen[s] = true
					todo = append(todo, s)
				}
			}
		}
		todo = todo[1:]
	}
	var out []string
	for rule := range g.rules {
		if !seen[rule] && !strings.Contains(rule, "#") {
			out = append(out, rule+" is never used")
		}
	}
	for token := range g.tokens {
		if !seen[token] {
			out = append(out, token+" is never used")
		}
	}
	sort.Strings(out)
	return out
}

// tokenClashes lists the ways one text could be read as two tokens. When no text is two
// tokens, and no token can read an operator or a part of one, the longest match is always one token.
// A keyword is the exception: it must be a NAME, and GRAMMAR says the keyword wins.
func (g *grammar) tokenClashes() []string {
	var names, out []string
	for name := range g.tokens {
		names = append(names, name)
	}
	sort.Strings(names)
	for i, a := range names {
		if g.tokens[a].FindStringIndex("") != nil {
			out = append(out, a+" can be empty")
		}
		for _, b := range names[i+1:] {
			if text, ok := g.shared(a, b); ok {
				out = append(out, fmt.Sprintf("%s and %s can both be %q", a, b, text))
			}
		}
	}
	quoted := map[string]bool{}
	for _, alternatives := range g.rules {
		for _, alternative := range alternatives {
			for _, s := range alternative {
				if s[0] == '\'' {
					quoted[s[1:len(s)-1]] = true
				}
			}
		}
	}
	for text := range quoted {
		for _, name := range names {
			if !g.reads(name, text) {
				continue
			}
			if name != "NAME" || g.tokens[name].FindString(text) != text {
				out = append(out, fmt.Sprintf("'%s' can be read as %s", text, name))
			}
		}
	}
	sort.Strings(out)
	return out
}

// reads tells whether a token can start with the text, or can end inside it: then the two are read
// from the same place.
func (g *grammar) reads(token, text string) bool {
	places := []uint32{uint32(g.programs[token].Start)}
	for _, r := range text {
		var next []uint32
		for _, place := range places {
			steps, end := g.stepsFrom(token, place)
			if end {
				return true
			}
			for _, inst := range steps {
				if inst.MatchRune(r) {
					next = append(next, inst.Out)
				}
			}
		}
		places = next
	}
	return len(places) > 0
}

// shared gives a shortest text that is a whole token of both rules, if there is one. It reads
// both at once, and tries every pair of places in them.
func (g *grammar) shared(a, b string) (text string, ok bool) {
	type place struct{ a, b uint32 }
	type step struct {
		place
		text string
	}
	todo := []step{{place{uint32(g.programs[a].Start), uint32(g.programs[b].Start)}, ""}}
	seen := map[place]bool{todo[0].place: true}
	for len(todo) > 0 {
		at := todo[0]
		todo = todo[1:]
		stepsA, endA := g.stepsFrom(a, at.a)
		stepsB, endB := g.stepsFrom(b, at.b)
		if endA && endB {
			return at.text, true
		}
		for _, instA := range stepsA {
			for _, instB := range stepsB {
				// Two sets of ranges overlap only if one holds the first character of a range
				// of the other.
				for _, r := range append(firstOfRanges(instA), firstOfRanges(instB)...) {
					next := place{instA.Out, instB.Out}
					if instA.MatchRune(r) && instB.MatchRune(r) && !seen[next] {
						seen[next] = true
						todo = append(todo, step{next, at.text + string(r)})
					}
				}
			}
		}
	}
	return "", false
}

// firstOfRanges gives the first character of every range a step can read.
func firstOfRanges(inst *syntax.Inst) []rune {
	if inst.Op == syntax.InstRuneAny || inst.Op == syntax.InstRuneAnyNotNL {
		return []rune{0}
	}
	var out []rune
	for i := 0; i < len(inst.Rune); i += 2 {
		out = append(out, inst.Rune[i])
	}
	return out
}

// stepsFrom gives the steps of a token that can read the next character at a place in it, and
// tells whether the token can end there.
func (g *grammar) stepsFrom(token string, start uint32) (out []*syntax.Inst, end bool) {
	prog := g.programs[token]
	seen := map[uint32]bool{}
	var visit func(pc uint32)
	visit = func(pc uint32) {
		if seen[pc] {
			return
		}
		seen[pc] = true
		switch inst := &prog.Inst[pc]; inst.Op {
		case syntax.InstAlt, syntax.InstAltMatch:
			visit(inst.Out)
			visit(inst.Arg)
		case syntax.InstCapture, syntax.InstNop, syntax.InstEmptyWidth:
			visit(inst.Out)
		case syntax.InstRune, syntax.InstRune1, syntax.InstRuneAny, syntax.InstRuneAnyNotNL:
			out = append(out, inst)
		case syntax.InstMatch:
			end = true
		}
	}
	visit(start)
	return out, end
}
