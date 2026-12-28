" silica_proof_symbols.vim: insert-mode mappings for Silica proof symbols.
" Only adds symbols; ASCII typing is unchanged.
"
" Scope: the mappings are global by default. To limit them to *.silica files,
" put  let g:silica_proof_symbols_scope = 'silica'  in your vimrc before this
" file is loaded.
if exists('g:loaded_silica_proof_symbols') | finish | endif
let g:loaded_silica_proof_symbols = 1
scriptencoding utf-8

let s:table = [
      \ ['Gamma', 'Γ'],
      \ ['vdash', '⊢'],
      \ ['rule', '─'],
      \ ['_1', '₁'],
      \ ['_2', '₂'],
      \ ['_n', 'ₙ'],
      \ ['ne', '≠'],
      \ ['neq', '≠'],
      \ ['le', '≤'],
      \ ['ge', '≥'],
      \ ['minus', '−'],
      \ ['cdot', '·'],
      \ ['and', '∧'],
      \ ['wedge', '∧'],
      \ ['or', '∨'],
      \ ['vee', '∨'],
      \ ['neg', '¬'],
      \ ['lnot', '¬'],
      \ ['Rightarrow', '⇒'],
      \ ['=>', '⇒'],
      \ ['Leftrightarrow', '⇔'],
      \ ['<=>', '⇔'],
      \ ['top', '⊤'],
      \ ['bot', '⊥'],
      \ ['forall', '∀'],
      \ ['all', '∀'],
      \ ['exists', '∃'],
      \ ['ex', '∃'],
      \ ['in', '∈'],
      \ ['notin', '∉'],
      \ ['mapsto', '↦'],
      \ ['dots', '…'],
      \ ['ldots', '…'],
      \ ['nu', 'ν'],
      \ ['llbracket', '⟦'],
      \ ['rrbracket', '⟧'],
      \ ['langle', '⟨'],
      \ ['rangle', '⟩'],
      \ ['subseteq', '⊆'],
      \ ['emptyset', '∅']
      \ ]

function! s:Map(buf) abort
  let l:b = a:buf ? '<buffer> ' : ''
  for [l:k, l:v] in s:table
    execute 'inoremap <silent> ' . l:b . '\' . l:k . ' ' . l:v
  endfor
endfunction

" Digraphs (CTRL-K then the two characters), an alternative to the mappings.
digraph |- 8866
digraph GG 915
digraph -: 9472
digraph != 8800
digraph =< 8804
digraph >= 8805
digraph -m 8722
digraph .M 183
digraph AN 8743
digraph OR 8744
digraph NO 172
digraph => 8658
digraph == 8660
digraph TT 8868
digraph FF 8869
digraph FA 8704
digraph TE 8707
digraph (- 8712
digraph !( 8713
digraph |> 8614
digraph .. 8230
digraph n* 957
digraph (_ 8838
digraph /0 8709

if get(g:, 'silica_proof_symbols_scope', 'global') ==# 'silica'
  augroup silica_proof_symbols
    autocmd!
    autocmd FileType silica call s:Map(1)
  augroup END
else
  call s:Map(0)
endif
