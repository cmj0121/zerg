" SPDX-License-Identifier: MIT
" Copyright (c) 2026 cmj

" Writes a .zg buffer in the style of zerg fmt before it is saved. Whatever goes wrong, the buffer is saved as it is.

augroup zerg
  autocmd!
  autocmd BufWritePre *.zg call s:format(expand('<afile>:t'))
  autocmd BufWritePost *.zg call s:show()
augroup END

" What the user has to know. It is shown after the save, whose own message would hide it.
let s:message = ''
let s:missing = 0

function! s:show() abort
  if s:message !=# ''
    redraw
    echohl WarningMsg
    echomsg s:message
    echohl None
    let s:message = ''
  endif
endfunction

function! s:format(name) abort
  let s:message = ''
  if !&modifiable
    return
  endif
  if !executable('zerg')
    if !s:missing
      let s:missing = 1
      let s:message = 'zerg is not in PATH: .zg files are saved without zerg fmt'
    endif
    return
  endif
  " zerg fmt gets a copy with the name of the file, since it reads a _test.zg as a file of tests.
  let dir = tempname()
  let copy = dir . '/' . a:name
  try
    call mkdir(dir)
    let old = getline(1, '$')
    if &fileformat ==# 'mac'
      " Its lines end with a '\r' alone, which zerg refuses.
      call writefile([join(old, "\r") . "\r"], copy, 'b')
    else
      call writefile(old, copy)
    endif
    let said = system('zerg fmt ' . shellescape(copy))
    if v:shell_error
      let line = get(split(said, "\n"), 0, 'zerg fmt exits with ' . v:shell_error)
      let s:message = substitute(line, '\V' . escape(dir . '/', '\'), '', 'g')
      return
    endif
    let new = readfile(copy)
    if new !=# old
      let view = winsaveview()
      let place = s:place(old, new, view.lnum, view.col)
      call s:replace(old, new)
      let view.topline += place[0] - view.lnum
      let [view.lnum, view.col] = place
      let view.curswant = view.col
      call winrestview(view)
    endif
    setlocal endofline fileformat=unix
  catch
    let s:message = 'zerg fmt: ' . v:exception
  finally
    call delete(dir, 'rf')
  endtry
endfunction

" Replaces only the lines from the first to the last one that differ, so marks and folds elsewhere stay.
function! s:replace(old, new) abort
  let most = min([len(a:old), len(a:new)])
  let head = 0
  while head < most && a:old[head] ==# a:new[head]
    let head += 1
  endwhile
  let tail = 0
  while tail < most - head && a:old[-1 - tail] ==# a:new[-1 - tail]
    let tail += 1
  endwhile
  let shared = most - tail
  if len(a:old) > most
    call deletebufline('%', shared + 1, len(a:old) - tail)
  endif
  if shared > head
    call setline(head + 1, a:new[head : shared - 1])
  endif
  if len(a:new) > most
    call append(shared, a:new[shared : len(a:new) - tail - 1])
  endif
endfunction

" What zerg fmt keeps of a line: it changes only blanks, ( ) and the order of the imports.
function! s:kept(text) abort
  return substitute(a:text, '[[:space:]()]', '', 'g')
endfunction

" The line and the column in new of the code at a line and a column of old.
function! s:place(old, new, lnum, col) abort
  let old = map(copy(a:old), 's:kept(v:val)')
  let new = map(copy(a:new), 's:kept(v:val)')
  let here = old[a:lnum - 1]
  let text = a:old[a:lnum - 1]
  let nth = strchars(s:kept(strpart(text, 0, a:col)))
  if here !=# '' && count(old, here) == 1 && count(new, here) == 1
    " The only line of its kind: an import may have moved.
    let at = index(new, here)
  else
    " The line with as many kept characters before it. A cursor after the last one of its line belongs to that one.
    let before = a:lnum > 1 ? strchars(join(old[: a:lnum - 2], '')) : 0
    let past = nth == strchars(here)
    let left = before + nth - past
    let at = 0
    while at < len(new) - 1 && left >= strchars(new[at])
      let left -= strchars(new[at])
      let at += 1
    endwhile
    if here ==# ''
      " An empty line comes right after that character, unless zerg fmt removed it.
      return [before > 0 && left == strchars(new[at]) - 1 ? min([at + 2, len(new)]) : at + 1, 0]
    endif
    let nth = left + past
  endif
  if get(a:new, at, '') ==# text
    return [at + 1, a:col]
  endif
  let col = match(get(a:new, at, ''), '[^[:space:]()]', 0, nth + 1)
  return [at + 1, col < 0 ? strlen(get(a:new, at, '')) : col]
endfunction
