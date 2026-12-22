" 返事をしないシェルと、書き込まれたら $DOCTOR_TEST_CLIP に残すクリップボード
if has('win32')
  let [&shell, &shellcmdflag] = ['powershell', '-NoProfile -Command Start-Sleep 40;']
else
  let &shell = expand('<sfile>:p:h:h') .. '/hang/shell'
endif
let s:clip = {'name': 'test'}
function! s:Copy(lines, type) abort
  call writefile(a:lines, $DOCTOR_TEST_CLIP, 'a')
endfunction
let s:clip.copy = {'+': function('s:Copy'), '*': function('s:Copy')}
let s:clip.paste = {'+': {-> [['kept'], 'v']}, '*': {-> [['kept'], 'v']}}
let g:clipboard = s:clip
set clipboard=unnamedplus
