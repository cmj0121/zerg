// SPDX-License-Identifier: MIT
// Copyright (c) 2026 cmj

package main

import (
	"os"
	"strings"
	"testing"
)

// The check is only worth something if it finds a fault that is there, so every case breaks
// GRAMMAR in one place.
func TestCheckFindsFaults(t *testing.T) {
	file, err := os.ReadFile("../../GRAMMAR")
	if err != nil {
		t.Fatal(err)
	}
	text := string(file)
	if problems := check(text); len(problems) > 0 {
		t.Fatalf("GRAMMAR itself is broken: %v", problems)
	}
	for _, fault := range []struct{ name, old, new, want string }{
		{"else without braces", "expr block ( 'else' block )?", "expr stmt ( 'else' stmt )?", "two readings"},
		{"a condition that creates a struct", "'if' expr block", "'if' value block", "two readings"},
		{"a list of a for that creates a struct", "( 'in' expr )?", "( 'in' value )?", "two readings"},
		{"any expression as a statement", "| 'continue'\n", "| 'continue' | expr\n", "two readings"},
		{"a sum that groups both ways", "mul_expr ( ( '+' | '-' | '|' | '^' ) mul_expr )*", "mul_expr | add_expr '+' add_expr", "two readings"},
		{"a block after a name in an expression", "NAME ( '.' NAME )* call_args? |", "NAME ( '.' NAME )* call_args? | NAME block |", "two readings"},
		{"a value of a variant that is a case", "taken       ::= NAME | '_'", "taken       ::= case_value | NAME", "two readings"},
		{"a case that ends without a line", "match_case NEWLINE ( match_case NEWLINE )*", "match_case match_case*", "two readings"},
		{"a call without parentheses", "NAME ( '.' NAME )* call_args? |", "NAME ( call_args | primary_expr )? |", "two readings"},
		{"a sum that recurses on the left", "mul_expr ( ( '+' | '-' | '|' | '^' ) mul_expr )*", "add_expr ( '+' | '-' ) mul_expr", "add_expr is left-recursive"},
		{"a left recursion through other rules", "'(' expr ')'", "'(' expr ')' | expr '!'", "operand is left-recursive"},
		{"a rule that never ends", "type        ::= NAME ( '.' NAME )* | 'object' | 'list' '[' type ']'", "type        ::= '[' type ']'", "type never ends"},
		{"a call of a call", "NAME ( '.' NAME )* call_args? |", "NAME ( '.' NAME )* call_args? call_args? |", "two readings"},
		{"a list without commas", "( expr ( ',' expr )* )? ']'", "expr* ']'", "two readings"},
		{"a rule that is not defined", "'for' expr (", "'for' range (", "not defined"},
		{"a rule that is not used", "| for_stmt |", "|", "for_stmt is never used"},
		{"a rule defined twice", "param       ::=", "params      ::=", "defined twice"},
		{"a group that is not closed", "( 'else' block )?", "( 'else' block", "not closed"},
		{"a name that starts like a number", "[A-Za-z_] [", "[0-9A-Za-z_] [", `INT and NAME can both be "0"`},
		{"a byte that is a name too", "BYTE    ::= 'b' [']", "BYTE    ::= 'b' | 'b' [']", `BYTE and NAME can both be "b"`},
		{"an operator that starts like a comment", "( '+' |", "( '#' |", "can be read as COMMENT"},
		{"a keyword that starts like an f-string", "'for'", "'f\"or'", `'f"or' can be read as FSTR`},
		{"a keyword that is not a name", "'mut'", "'mut!'", "can be read as NAME"},
		{"a token that can be empty", "[ \\t] [ \\t]*", "[ \\t]*", "SPACE can be empty"},
	} {
		if !strings.Contains(text, fault.old) {
			t.Errorf("%s: GRAMMAR has changed, so this fault must be written again", fault.name)
			continue
		}
		problems := strings.Join(check(strings.Replace(text, fault.old, fault.new, 1)), "\n")
		if !strings.Contains(problems, fault.want) {
			t.Errorf("%s: wanted %q, got %q", fault.name, fault.want, problems)
		}
	}
}
