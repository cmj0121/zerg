" SPDX-License-Identifier: MIT
" Copyright (c) 2026 cmj

" The checks of scripts/vim.sh, which runs them in an empty folder with zerg in PATH. They write ok, or what is wrong,
" to the file result.

" Open(name, lines): a file with these lines, in a buffer
function! Open(name, lines) abort
  call writefile(a:lines, a:name)
  execute 'edit!' fnameescape(a:name)
endfunction

" Formatted(name): what zerg fmt makes of the file
function! Formatted(name) abort
  call mkdir('want', 'p')
  call writefile(readfile(a:name, 'b'), 'want/' . a:name, 'b')
  let said = system('zerg fmt ' . shellescape('want/' . a:name))
  call assert_equal(0, v:shell_error, a:name . ': ' . said)
  return readfile('want/' . a:name, 'b')
endfunction

" Saves(name, lines): saving the lines writes what zerg fmt makes of them
function! Saves(name, lines) abort
  call Open(a:name, a:lines)
  let want = Formatted(a:name)
  write
  call assert_equal(want, readfile(a:name, 'b'), a:name)
  call assert_equal(0, &modified, a:name)
endfunction

" Stays(what, before, after): saving moves the cursor from the | in the lines before to the | in the lines after
function! Stays(what, before, after) abort
  call Open('stays.zg', map(copy(a:before), 'substitute(v:val, "|", "", "")'))
  let lnum = match(a:before, '|')
  call cursor(lnum + 1, stridx(a:before[lnum], '|') + 1)
  write
  let line = getline('.')
  let at = col('.') - 1
  let lines = getline(1, '$')
  let lines[line('.') - 1] = strpart(line, 0, at) . '|' . strpart(line, at)
  call assert_equal(a:after, lines, a:what)
endfunction

" Kept(what, message): saving keeps the lines of the buffer, and says only the message
function! Kept(what, message) abort
  let lines = getline(1, '$')
  messages clear
  write
  call assert_equal(lines, getline(1, '$'), a:what)
  call assert_equal(lines, readfile(expand('%')), a:what)
  call assert_equal(0, &modified, a:what)
  let shown = filter(split(execute('messages'), "\n"), 'v:val =~# "zerg\\|expected"')
  call assert_equal(a:message ==# '' ? [] : [a:message], shown, a:what)
endfunction

function! Checks() abort
  let messy = ['', 'import "strings"', 'import  "io"', '', '', '# é', 'fn main( ) {', '  x:=(1+2)', '',
    \ '    if x==3 {', '', '    }', '    print "é (x)"   # (done)', '}', '', '']

  call Saves('messy.zg', messy)
  call Saves('formatted.zg', ['fn main() {', '}'])
  call Saves('empty.zg', [])
  call Saves('blank.zg', ['', '', ''])
  call Saves("a 'name' $x.zg", messy)
  call Saves('a_test.zg', ['fn test_a( ) {', '}'])

  " The new name of :write decides, and a part of a buffer is not a program.
  call Open('other.txt', messy)
  write other.zg
  call assert_equal(readfile('want/messy.zg'), readfile('other.zg'), 'another name')
  call Open('part.txt', messy)
  2,3write part.zg
  call assert_equal(messy[1:2], readfile('part.zg'), 'a part')

  " A file without a last line end gets one, as from zerg fmt.
  call writefile(['fn main() {}'], 'eol.zg', 'b')
  edit! eol.zg
  setlocal nofixendofline
  write
  call assert_equal(['fn main() {}', ''], readfile('eol.zg', 'b'), 'the last line end')

  call Stays('spaces', ['fn main() {', '  x:=1', '  y  :=  x+|x', '}'],
    \ ['fn main() {', "\tx := 1", "\ty := x + |x", '}'])
  call Stays('lines that go', ['', '', 'fn main() {', '', '', '  x := 1', '', '', '  pri|nt x', '}'],
    \ ['fn main() {', "\tx := 1", '', "\tpri|nt x", '}'])
  call Stays('an import', ['import "strings"', 'import "i|o"', 'fn main() {', '}'],
    \ ['import "i|o"', 'import "strings"', '', 'fn main() {}'])
  call Stays('after the imports', ['import "strings"', 'import "io"', 'fn main() {', ' print "a"', ' print "|a"', '}'],
    \ ['import "io"', 'import "strings"', '', 'fn main() {', "\tprint \"a\"", "\tprint \"|a\"", '}'])
  call Stays('( ) that go', ['fn main() {', '  x := ((1) + |2)', '}'], ['fn main() {', "\tx := 1 + |2", '}'])
  call Stays('text', ['fn main() {', '  print "éé"+"é|b"', '}'], ['fn main() {', "\tprint \"éé\" + \"é|b\"", '}'])
  call Stays('an empty line', ['fn main() {', '  x := 1', '|', '  print x', '}'],
    \ ['fn main() {', "\tx := 1", '|', "\tprint x", '}'])
  call Stays('a line that stays', ['', 'fn main|() {', "\tprint 1", '}'], ['fn main|() {', "\tprint 1", '}'])

  " One undo takes back the format, and only that.
  call Open('undo.zg', messy)
  let &undolevels = &undolevels
  call setline(1, '# mine')
  let &undolevels = &undolevels
  let mine = getline(1, '$')
  write
  call assert_notequal(mine, getline(1, '$'), 'undo: nothing is formatted')
  undo
  call assert_equal(mine, getline(1, '$'), 'undo')

  " Folds and marks of the lines that stay are kept, and a closed fold hides no line from the format.
  call Open('fold.zg', ['fn main() {', "\tprint 1", '', '', "\tprint 2", "\tprint 3", '}'])
  setlocal foldmethod=manual
  2,5fold
  6mark a
  write
  call assert_equal(Formatted('fold.zg'), readfile('fold.zg', 'b'), 'a fold')
  call assert_equal("\tprint 3", getline("'a"), 'a mark')

  call Open('wrong.zg', ['fn main( {', '  x:=1', '}'])
  call Kept('a syntax error', "wrong.zg:1:10: expected ')', found '{' [E113]")
  call Open('dos.zg', ['fn  main() {}'])
  setlocal fileformat=dos
  write
  call assert_equal(['fn main() {}', ''], readfile('dos.zg', 'b'), 'the line end \r\n')
  call Open('mac.zg', ['fn  main() {}'])
  setlocal fileformat=mac
  write
  call assert_equal(["fn  main() {}\r"], readfile('mac.zg', 'b'), 'a line end that zerg refuses')

  " A zerg that fails and says nothing, and then no zerg.
  call mkdir('none')
  call mkdir('silent')
  call writefile(['#!/bin/sh', 'exit 3'], 'silent/zerg')
  call setfperm('silent/zerg', 'rwxr-xr-x')
  let path = $PATH
  let $PATH = getcwd() . '/silent:/usr/bin:/bin'
  call Open('silent.zg', messy)
  call Kept('a zerg that fails', 'zerg fmt exits with 3')
  let $PATH = getcwd() . '/none'
  call Open('none.zg', messy)
  call Kept('no zerg', 'zerg is not in PATH: .zg files are saved without zerg fmt')
  call Kept('no zerg, a second time', '')
  let $PATH = path
  call Saves('back.zg', messy)
endfunction

try
  call Checks()
catch
  call add(v:errors, v:throwpoint . ': ' . v:exception)
endtry
call writefile(empty(v:errors) ? ['ok'] : v:errors, 'result')
qall!
