// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 cmj

package main

import "strings"

// Emit writes a program as C. For now the only program it can write is the empty main.
func Emit(program []*Function) (string, error) {
	var main *Function
	for _, f := range program {
		switch {
		case f.Name.Text != "main":
			return "", errorAt(f.Name.Pos, "a function other than main is not supported yet")
		case main != nil:
			return "", errorAt(f.Name.Pos, "main is already declared")
		case len(f.Params) > 0:
			return "", errorAt(f.Params[0].Name.Pos, "main takes no parameters")
		case f.Return != nil:
			return "", errorAt(f.Return.Pos, "main returns nothing")
		case len(f.Body) > 0:
			return "", errorAt(f.Body[0].Token.Pos, "a statement is not supported yet")
		}
		main = f
	}
	if main == nil {
		return "", errorAt(0, "the program has no main")
	}

	var c strings.Builder
	c.WriteString("#include \"zerg.h\"\n\n")
	c.WriteString("void f_main(void);\n\n")
	c.WriteString("void f_main(void) {\n}\n\n")
	c.WriteString("int main(int argc, char **argv) {\n")
	c.WriteString("\tzg_start(argc, argv);\n\tf_main();\n\treturn zg_end();\n}\n")
	return c.String(), nil
}
