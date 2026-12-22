let &runtimepath = expand("<sfile>:p:h") .. "," .. &runtimepath
let mapleader = ' '
nnoremap Q gq
nnoremap Q :NoSuchCommand<CR>
nnoremap <leader>a :call <SID>Local()<CR>
nnoremap <leader>b :call <SID>Missing()<CR>
nnoremap <leader>c :call nothere#func()<CR>
nnoremap <leader>d :call here#func()<CR>
nnoremap <leader>e :call here#typo()<CR>
nnoremap <leader>f :Prog<CR>
nnoremap <leader>g <Plug>(tuner-x)
nmap <leader>h <Plug>(tuner-x)
nmap <leader>i <Plug>(tuner-none)
nnoremap <leader>j <Cmd>One<CR>
nnoremap <leader>jj <Cmd>Good<CR>
nnoremap <leader>k :wq<CR>
nnoremap <silent> <Plug>(tuner-x) :<C-u>Good<CR>
inoremap <C-x><C-z> <Esc>:Good<CR>a
nnoremap <leader>m :call popup_create('x', {})<CR>
nnoremap <leader>n :silent! NoSuch<CR>
nnoremap <leader>o :Good <Bar> NoSuch<CR>
nnoremap <expr> <leader>p here#func() ? 'a' : 'b'
nnoremap gone x
nunmap gone
nnoremap dd "_dd
execute 'nnoremap <leader>q ' .. ':Good<CR>'
nnoremap <leader>q :Good<Bar>Good<CR>
function! s:Local() abort
  call system('nvim --version')
endfunction
command! Good echo 1
command! -nargs=1 One echo <q-args>
command! Prog call system('no-such-program --x')
command! Guard call s:Guard()
function! s:Guard() abort
  if has('nvim')
    echo 1
  else
    call term_start('x')
  endif
endfunction
lua << LUA
vim.keymap.set('n', '<leader>l', function() require('no.such.module').go() end)
vim.keymap.set('n', '<leader>r', function() vim.cmd('NoSuch') end)
vim.keymap.set('n', '<leader>s', function() require('vim.lsp') end)
vim.keymap.set('n', '<leader>k', ':Good<CR>')
LUA
autocmd BufRead,BufNewFile *.tunertest setfiletype tunertest
autocmd FileType tunertest nnoremap <buffer> <leader>d :Good<CR>
nnoremap <leader>t :<Up>
nnoremap <leader>u :call <SID>Guards()<CR>
nnoremap <leader>v :call <SID>Heredoc()<CR>
nmap <leader>x <Plug>(tuner-x)<Plug>(tuner-v)
vnoremap <Plug>(tuner-v) y
nnoremap <leader>y :Snr<CR>
nnoremap <leader>z :One a<CR>
nnoremap c "_c
nnoremap z <C-q>
nnoremap <Char-0xE05D> :Good<CR>
silent! nnoremap <unique> <leader>z :NotUsed<CR>
command! Snr call <SID>Local2()
function! s:Local2() abort
  return has('nvim') ? 1 : job_status(x) ==# 'run'
endfunction
function! s:Guards() abort
  if !has('nvim') | return job_start('x') | endif
  if has('nvim')
    return 1
  endif
  call popup_create('x', {})
endfunction
function! s:Heredoc() abort
  let l:x =<< trim END
    NoSuchThing
  END
  return x
endfunction
nnoremap \| x
set wildmenu!
set smartcase
set shiftwidth=2
set sw=4
set nocompatible
set omnifunc=here#typo
set whichwrap+=h
set whichwrap+=l
autocmd User TunerA call here#typo()
autocmd User TunerB echo 1
autocmd User TunerB echo 1
autocmd User TunerC call here#func()
set selection=exclusive
lua << LSP
if vim.lsp.config then
  local function start(exe) return function(d) return vim.lsp.rpc.start({ exe }, d) end end
  vim.lsp.config('docfn_ok', { cmd = start('nvim'), filetypes = { 'docfn' } })
  vim.lsp.config('docfn_ng', { cmd = start('no-such-server'), filetypes = { 'docfn' } })
  vim.lsp.config('docfn_no', { cmd = function() vim.lsp.log.error('docfn: gave up') end, filetypes = { 'docfn' } })
  vim.lsp.enable({ 'docfn_ok', 'docfn_ng', 'docfn_no' })
end
LSP
