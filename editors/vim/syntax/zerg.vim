" SPDX-License-Identifier: MIT
" Copyright (c) 2026 cmj

" The syntax of Zerg, as in GRAMMAR. Where two items match at the same place, Vim takes a
" keyword first, and then the item that is defined last.

if exists('b:current_syntax')
  finish
endif

" ---- Keywords ----

syntax keyword zergKeyword mut pub const impl spec
syntax keyword zergInclude import as
syntax keyword zergKeyword fn skipwhite nextgroup=zergFunction
syntax keyword zergKeyword struct skipwhite nextgroup=zergStruct
syntax keyword zergKeyword enum skipwhite nextgroup=zergEnum
syntax keyword zergObject object
syntax keyword zergConditional if elif else match _
syntax keyword zergRepeat for in break continue
syntax keyword zergStatement print assert return
syntax keyword zergList list skipwhite nextgroup=zergItems
syntax keyword zergWordOperator and or not
syntax keyword zergBoolean true false

" ---- Names ----

" A name is a function where it is declared or called. The builtins are no keywords, so they
" stand out only where they are called.
syntax match zergFunction "\<\h\w*\>" contained
syntax match zergCall "\<\h\w*\>\ze\s*("
syntax match zergBuiltin "\<\%(arg\|program_folder\|file_exists\|len\|byte_at\|slice\|cc\|run_c\|test_file\|fail\|internal_error\)\>\ze\s*("

" A struct and an enum are types where they are defined, and a struct before the '{' of its fields.
syntax match zergStruct "\<\h\w*\>" contained
syntax match zergEnum "\<\h\w*\>" contained skipwhite nextgroup=zergVariants
syntax match zergCreated "\<\h\w*\>\ze{"

" A type follows ':' or '->', or converts a value, as in str(1). Anywhere else, 'str' is just a
" name. A result is always a type; what follows a ':' may be the value of a field.
syntax match zergType "\<\%(int\|uint\|byte\|rune\|float\|bool\|str\)\>" contained
syntax match zergResult "\<\h\w*\>\%(\.\h\w*\)*" contained contains=zergObject
" The type of the items of a list follows its '[', and is perhaps a list too.
syntax match zergItems "\[" contained skipwhite nextgroup=zergList,zergResult
" A parameter may have a &mut before its type.
syntax match zergReference "&\s*mut\>" contained skipwhite nextgroup=zergType
syntax match zergConversion "\<\%(int\|uint\|byte\|rune\|float\|str\)\>\ze\s*("

" The variants of an enum, each with the types of its values in ( ).
syntax region zergVariants start="{" end="}" contained contains=zergHeld,zergComment
syntax region zergHeld start="(" end=")" contained contains=zergType,zergObject,zergList,zergComment

" ---- Operators ----

syntax match zergOperator "[-+*/%<>=&|^~]\|//\|=>\|[=!<>:]=\|\.\.=\?"
syntax match zergColon ":=\@!" skipwhite nextgroup=zergReference,zergType
syntax match zergArrow "->" skipwhite nextgroup=zergList,zergResult

" ---- Literals ----

" A number has no leading zero, but in hex, and no letter, digit or '_' directly after it.
syntax match zergNumberError "\<\d\w*"
" A FLOAT comes last, or its first digits would be an INT.
syntax match zergNumber "\<\%(0\|[1-9]\d*\|0x\x\+\)\>"
syntax match zergNumber "\<\%(0\|[1-9]\d*\)\%(\.\d\+\%(e-\?\d\+\)\?\|e-\?\d\+\)\>"

" A string ends on its line, and knows only the escapes \n, \r, \t, \0, \" and \\.
syntax region zergString start=+"+ end=+"+ end=+$+ contains=zergEscapeError,zergEscape,@Spell

" An f-string is one too, with an expression in each {...}. '{{' and '}}' are the characters '{'
" and '}'. What cannot be in one, such as a string, is an error.
syntax region zergFString start=+\<f"+ end=+"+ end=+$+ contains=zergEscapeError,zergEscape,zergBraceError,zergEmbedded,zergBrace,@Spell
syntax match zergBraceError "[{}]" contained
syntax region zergEmbedded matchgroup=zergEmbeddedBrace start="{" end="}" oneline contained contains=TOP,zergString,zergFString,zergComment
syntax match zergBrace "{{\|}}" contained
syntax match zergEmbeddedError +["#{]+ contained containedin=zergEmbedded
syntax match zergEscapeError "\\." contained
syntax match zergEscape "\\[nrt0\"\\]" contained

" A rune, as 'a', or a byte, as b'a', is one character or one of the escapes \n, \r, \t, \0, \' and \\.
syntax match zergCharacter "\%(\<b\)\?'\%([^'\\]\|\\[nrt0'\\]\)'"

" ---- Comments ----

syntax keyword zergTodo TODO FIXME XXX contained
syntax match zergComment "#.*" contains=zergTodo,@Spell

highlight default link zergKeyword Keyword
highlight default link zergInclude Include
highlight default link zergConditional Conditional
highlight default link zergRepeat Repeat
highlight default link zergStatement Statement
highlight default link zergWordOperator Operator
highlight default link zergBoolean Boolean
highlight default link zergFunction Function
highlight default link zergCall Function
highlight default link zergBuiltin Special
highlight default link zergType Type
highlight default link zergReference Keyword
highlight default link zergList Type
highlight default link zergResult Type
highlight default link zergStruct Type
highlight default link zergEnum Type
highlight default link zergCreated Type
highlight default link zergObject Type
highlight default link zergConversion Type
highlight default link zergOperator Operator
highlight default link zergColon Delimiter
highlight default link zergArrow Operator
highlight default link zergNumber Number
highlight default link zergNumberError Error
highlight default link zergCharacter Character
highlight default link zergString String
highlight default link zergFString String
highlight default link zergEscape SpecialChar
highlight default link zergBrace SpecialChar
highlight default link zergBraceError Error
highlight default link zergEmbeddedBrace Special
highlight default link zergEmbeddedError Error
highlight default link zergEscapeError Error
highlight default link zergTodo Todo
highlight default link zergComment Comment

let b:current_syntax = 'zerg'
