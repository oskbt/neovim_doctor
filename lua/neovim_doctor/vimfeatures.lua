--- Vim から受け継いだ機能を、利用者のオプションのもとで実際に動かす。
--- 割り当てを通さず (normal!)、autocmd も止めて、一時バッファの中だけで試す。
local H, tr, check, changed, shell = ...

--- 使い捨てのタブとバッファの中で fn を動かし、オプションを元に戻す。
local function sandbox(lines, fn)
  -- 'clipboard' に unnamedplus などがあると、削除やコピーで OS のクリップボードを書き換えてしまう
  local clipboard = vim.o.clipboard
  vim.o.clipboard = ''
  local ei, sel, so = vim.o.eventignore, vim.fn.getreginfo('z'), vim.fn.getreginfo('"')
  vim.o.eventignore = 'all'
  vim.cmd('tabnew')
  local tab = vim.api.nvim_get_current_tabpage()
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype, vim.bo[buf].swapfile = 'nofile', false
  vim.api.nvim_buf_set_lines(buf, 0, -1, true, lines)
  vim.bo[buf].undolevels = vim.bo[buf].undolevels
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local ok, a, b = pcall(fn, buf)
  pcall(vim.cmd, 'silent! only!')
  if vim.api.nvim_tabpage_is_valid(tab) and #vim.api.nvim_list_tabpages() > 1 then
    vim.api.nvim_set_current_tabpage(tab)
    vim.cmd('silent! tabclose!')
  end
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
  vim.fn.setreg('z', sel)
  vim.fn.setreg('"', so)
  vim.o.eventignore = ei
  vim.o.clipboard = clipboard
  if not ok then
    error(a, 0)
  end
  return a, b
end

local function text()
  return vim.api.nvim_buf_get_lines(0, 0, -1, true)
end
local function normal(keys)
  vim.cmd({ cmd = 'normal', bang = true, args = { vim.keycode(keys) } })
end
--- 挿入モードの補完などは、入力の列に入れないと動かない
local function type_keys(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), 'ntx', false)
end

--- 結果が標準と違うとき、関わるオプションのうち変えてあるものを添える。
local function blame(options)
  local out = {}
  for _, name in ipairs(options or {}) do
    local place = changed[name]
    if place then
      out[#out + 1] = ('%s=%s'):format(name, place)
    end
  end
  return #out > 0 and table.concat(out, ' ') or nil
end

--- @param keys string[] 関わる標準のキー (モード:キー)
--- @param options string[]
local function try(group, name, keys, options, lines, fn, want)
  check(group, name, function()
    local got = sandbox(lines, fn)
    if not vim.deep_equal(got, want) then
      local why = blame(options)
      return why and 'replaced' or false, why and tr('標準と動きが違う: ') .. why or tr('結果が違う')
    end
    for _, k in ipairs(keys) do
      local mode, lhs = k:match('^(%a):(.+)$')
      local m = H.get(lhs, mode)
      if m.lhs and not H.defaults[mode .. m.lhsraw] then
        return 'replaced', tr('%s が割り当て直されている'):format(lhs)
      end
    end
    return true
  end)
end

local G = tr('移動と選択')
try(G, tr('w b e  単語の移動'), { 'n:w', 'n:b', 'n:e' }, { 'iskeyword' }, { 'foo_bar baz-qux end' }, function()
  normal('w')
  local a = vim.fn.col('.')
  normal('ww')
  return { a, vim.fn.col('.') }
end, { 9, 13 })
try(G, tr('f t ; ,  文字への移動'), { 'n:f', 'n:t', 'n:;', 'n:,' }, { 'cpoptions' }, { 'a.b.c.d' }, function()
  normal('f.;')
  local a = vim.fn.col('.')
  normal(',')
  return { a, vim.fn.col('.') }
end, { 4, 2 })
try(G, tr('%  対応する括弧'), { 'n:%' }, { 'matchpairs' }, { '(a [b] c)' }, function()
  normal('%')
  return vim.fn.col('.')
end, 9)
try(G, tr('{ }  段落の移動'), { 'n:{', 'n:}' }, {}, { 'a', 'a', '', 'b' }, function()
  normal('}')
  return vim.fn.line('.')
end, 3)
try(G, tr('v  選択して削除'), { 'n:v', 'x:d' }, { 'selection' }, { 'abcdef' }, function()
  normal('vlld')
  return text()
end, { 'def' })
try(G, tr('<C-v>  矩形選択と I による挿入'), { 'n:<C-v>', 'x:I' }, { 'selection', 'virtualedit' }, { 'ab', 'ab', 'ab' }, function()
  normal('<C-v>jjI- <Esc>')
  return text()
end, { '- ab', '- ab', '- ab' })
try(G, tr('gv  同じ範囲を選び直す'), { 'n:gv' }, {}, { 'a', 'b', 'c' }, function()
  normal('Vj<Esc>Ggvd')
  return text()
end, { 'c' })
try(G, tr('ma `a  マーク'), { 'n:m', 'n:`' }, {}, { 'abc', 'x' }, function()
  normal('llmaj`a')
  return { vim.fn.line('.'), vim.fn.col('.') }
end, { 1, 3 })
try(G, tr("''  直前の位置へ戻る"), { "n:'" }, {}, { 'a', 'b', 'c' }, function()
  normal("G''")
  return vim.fn.line('.')
end, 1)
try(G, tr('<C-o>  ジャンプの履歴'), { 'n:<C-o>', 'n:<Tab>' }, { 'jumpoptions' }, { 'a', 'b', 'c' }, function()
  normal('G<C-o>')
  return vim.fn.line('.')
end, 1)
try(G, tr('g;  変更した場所へ戻る'), { 'n:g;' }, {}, { 'a', 'b', 'c' }, function()
  normal('xGg;')
  return vim.fn.line('.')
end, 1)

G = tr('編集')
try(G, tr('.  繰り返し'), { 'n:.' }, { 'cpoptions' }, { 'abcd' }, function()
  normal('x..')
  return text()
end, { 'd' })
try(G, tr('>>  字下げ'), { 'n:>' }, { 'shiftwidth', 'expandtab', 'tabstop', 'shiftround' }, { 'a' }, function()
  normal('>>')
  return text()[1]:match('^%s+a$') ~= nil
end, true)
try(G, tr('J  行の連結'), { 'n:J' }, { 'joinspaces', 'formatoptions' }, { 'a.', '  b' }, function()
  normal('J')
  return text()
end, { 'a. b' })
try(G, tr('gU gu ~  大文字と小文字'), { 'n:gU', 'n:~' }, { 'tildeop' }, { 'abc' }, function()
  normal('gUiw~')
  return text()
end, { 'aBC' })
try(G, tr('cw  単語の置き換え'), { 'n:c' }, { 'cpoptions' }, { 'foo bar' }, function()
  normal('cwX<Esc>')
  return text()
end, { 'X bar' })
try(G, tr('gq  整形'), { 'n:gq' }, { 'textwidth', 'formatoptions', 'formatexpr', 'formatprg' }, { 'aaa bbb ccc' }, function()
  vim.bo.textwidth = 5
  normal('gqq')
  return text()
end, { 'aaa', 'bbb', 'ccc' })
try(G, tr('<BS>  挿入モードで前の文字を消す'), { 'i:<BS>' }, { 'backspace' }, { 'ab' }, function()
  normal('A<BS><Esc>')
  return text()
end, { 'a' })
try(G, tr('<C-a>  8 進数や 16 進数'), { 'n:<C-a>' }, { 'nrformats' }, { '007', '0x0f' }, function()
  normal('<C-a>j<C-a>')
  return text()
end, { '008', '0x10' })
try(G, tr(':earlier  時間をさかのぼる'), {}, { 'undolevels' }, { 'abc' }, function()
  normal('x')
  vim.bo.undolevels = vim.bo.undolevels -- 元に戻す単位を分ける
  normal('x')
  vim.cmd('silent earlier 2')
  return text()
end, { 'abc' })

G = tr('レジスタ')
try(G, tr('"ayy  名前付きレジスタ'), { 'n:"', 'n:y', 'n:p' }, {}, { 'a', 'b' }, function()
  normal('"zyyj"zp')
  return text()
end, { 'a', 'b', 'a' })
try(G, tr('"A  レジスタへの追記'), { 'n:"', 'n:y' }, {}, { 'a', 'b' }, function()
  normal('"zyyj"Zyy')
  return vim.fn.getreg('z')
end, 'a\nb\n')
try(G, tr('"_  レジスタに入れずに消す'), { 'n:"', 'n:d' }, {}, { 'a', 'b' }, function()
  vim.fn.setreg('"', 'keep')
  normal('"_dd')
  return vim.fn.getreg('"')
end, 'keep')
try(G, tr('<C-r>  挿入モードでレジスタを貼る'), { 'i:<C-r>' }, {}, { '' }, function()
  vim.fn.setreg('z', 'xyz')
  normal('i<C-r>z<Esc>')
  return text()
end, { 'xyz' })
try(G, tr('<C-r>=  式の結果を入れる'), { 'i:<C-r>' }, {}, { '' }, function()
  normal('i<C-r>=1+2<CR><Esc>')
  return text()
end, { '3' })

G = tr('検索と置換')
try(G, tr('/  検索'), { 'n:/', 'n:n' }, { 'magic', 'ignorecase', 'smartcase' }, { 'x', 'abc', 'x', 'abc' }, function()
  vim.cmd('silent /ab.')
  normal('n')
  return vim.fn.line('.')
end, 4)
try(G, tr('/ABC  大文字を区別する'), {}, { 'ignorecase', 'smartcase' }, { 'x', 'abc', 'ABC' }, function()
  return vim.fn.search('ABC')
end, 3)
try(G, tr('/abc  小文字だけの検索が大文字に当たらない'), {}, { 'ignorecase', 'smartcase' }, { 'x', 'ABC', 'abc' }, function()
  return vim.fn.search('abc')
end, 3)
try(G, tr('最後まで行ったら先頭へ戻る'), {}, { 'wrapscan' }, { 'abc', 'x' }, function()
  normal('G')
  return vim.fn.search('abc')
end, 1)
try(G, tr('*  カーソルの単語を探す'), { 'n:*' }, { 'iskeyword' }, { 'foo_bar', 'foo', 'foo_bar' }, function()
  normal('*')
  return vim.fn.line('.')
end, 3)
try(G, tr(':s  置換 (g を付けないと行の最初だけ)'), {}, { 'gdefault' }, { 'a a a' }, function()
  vim.cmd('silent s/a/b/')
  return text()
end, { 'b a a' })
try(G, tr(':s  正規表現 (\\v と後方参照)'), {}, { 'magic', 'regexpengine' }, { 'foo=bar' }, function()
  vim.cmd([[silent s/\v(\w+)\=(\w+)/\2=\1/]])
  return text()
end, { 'bar=foo' })
try(G, tr(':g  当てはまる行に実行'), {}, {}, { 'a', 'b', 'a' }, function()
  vim.cmd('silent g/a/d')
  return text()
end, { 'b' })
try(G, tr(':sort u  並べ替え'), {}, {}, { 'b', 'a', 'b' }, function()
  vim.cmd('sort u')
  return text()
end, { 'a', 'b' })
try(G, tr(':vimgrep と quickfix'), {}, {}, { 'a' }, function()
  local f = vim.fn.tempname()
  vim.fn.writefile({ 'x', 'needle' }, f)
  vim.cmd('silent lvimgrep /needle/j ' .. vim.fn.fnameescape(f))
  local l = vim.fn.getloclist(0)
  vim.fn.delete(f)
  return { #l, l[1] and l[1].lnum }
end, { 1, 2 })

G = tr('折りたたみ')
try(G, tr('zf zo zc  手で折りたたむ'), { 'n:zf', 'n:zo', 'n:zc' }, { 'foldenable', 'foldmethod' }, { 'a', 'b', 'c' }, function()
  vim.wo.foldmethod = 'manual'
  normal('zfj')
  local a = vim.fn.foldclosedend(1)
  normal('zo')
  return { a, vim.fn.foldclosed(1) }
end, { 2, -1 })
try(G, tr('字下げで折りたたむ'), {}, { 'foldenable', 'foldlevel', 'foldlevelstart', 'foldminlines', 'foldignore' }, { 'a', '  b', '  c', 'd' }, function()
  vim.bo.shiftwidth = 2
  vim.wo.foldmethod = 'indent'
  vim.wo.foldlevel = 0
  return vim.fn.foldclosed(3)
end, 2)

G = tr('補完')
try(G, tr('<C-n>  単語の補完'), { 'i:<C-n>' }, { 'complete', 'completeopt', 'autocomplete' }, { 'foobarbaz', '' }, function()
  type_keys('Gifoo<C-x><C-n><Esc>')
  return text()[2]
end, 'foobarbaz')
try(G, tr('<C-x><C-l>  行の補完'), { 'i:<C-x>', 'i:<C-x><C-l>' }, { 'completeopt' }, { 'foo bar baz', '' }, function()
  type_keys('Gifoo<C-x><C-l><Esc>')
  return text()[2]
end, 'foo bar baz')
try(G, tr('<C-x><C-f>  ファイル名の補完'), { 'i:<C-x>', 'i:<C-x><C-f>' }, { 'isfname', 'completeopt', 'wildignore' }, { '' }, function()
  local dir = vim.fs.normalize(vim.fn.tempname())
  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile({}, dir .. '/tunerfile')
  type_keys('iopen ' .. dir .. '/tun<C-x><C-f><Esc>')
  local got = text()[1]:gsub('\\', '/')
  vim.fn.delete(dir, 'rf')
  return got == 'open ' .. dir .. '/tunerfile'
end, true)
try(G, tr('コマンドラインの補完'), {}, { 'wildoptions', 'wildignore' }, { '' }, function()
  return vim.tbl_contains(vim.fn.getcompletion('edi', 'command'), 'edit')
end, true)

G = tr('ファイルとウィンドウ')
try(G, tr('gf  カーソルのファイル名を開く'), { 'n:gf' }, { 'isfname' }, { 'see tuner.txt here' }, function()
  normal('w')
  return vim.fn.expand('<cfile>')
end, 'tuner.txt')
check(G, tr(':w  保存して読み直す (日本語)'), function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local file = dir .. '/a.txt'
  local ok, got = pcall(sandbox, { 'あいう', '①～' }, function()
    vim.bo.buftype = ''
    vim.bo.undofile = false
    vim.cmd('silent noautocmd write ' .. vim.fn.fnameescape(file))
    vim.cmd('silent noautocmd edit ' .. vim.fn.fnameescape(file))
    vim.bo.undofile = false
    return { text(), vim.bo.fileencoding }
  end)
  vim.fn.delete(dir, 'rf')
  if not ok then
    return false, tostring(got):match('E%d+.*') or tostring(got)
  end
  if not vim.deep_equal(got[1], { 'あいう', '①～' }) then
    return false, tr('文字が変わる: ') .. (blame({ 'fileencodings', 'fileencoding' }) or got[2])
  end
  return true
end)
try(G, tr(':split :vsplit  ウィンドウの分割'), {}, { 'winminheight', 'winminwidth', 'winheight' }, { 'a' }, function()
  vim.cmd('split')
  vim.cmd('vsplit')
  return vim.fn.winnr('$')
end, 3)
try(G, tr('保存していないバッファから移る'), {}, { 'hidden' }, { 'a' }, function(buf)
  vim.bo[buf].buftype = ''
  vim.bo[buf].modified = true
  local ok = pcall(vim.cmd, 'enew')
  vim.bo[buf].modified = false
  return ok
end, true)
try(G, tr(':diffthis  差分の表示'), {}, { 'diffopt', 'diffexpr' }, { 'a', 'b' }, function()
  vim.cmd('diffthis')
  vim.cmd('vnew')
  vim.api.nvim_buf_set_lines(0, 0, -1, true, { 'a', 'x' })
  vim.cmd('diffthis')
  local id = vim.fn.diff_hlID(2, 1)
  vim.cmd('diffoff!')
  vim.cmd('bwipeout!')
  return vim.fn.synIDattr(id, 'name') ~= ''
end, true)
check(G, tr(':r !  コマンドの出力を取り込む'), function()
  local ok, why = shell('echo tuner', 'tuner')
  if not ok then
    return false, why
  end
  return sandbox({ '' }, function()
    vim.cmd('silent r !echo tuner')
    return table.concat(text()):find('tuner') ~= nil
  end), tr("'shell' が %s のとき失敗する"):format(vim.o.shell)
end)
check(G, tr(':%!  外部コマンドに通す'), function()
  local ok, why = shell('sort', 'a b', { 'b', 'a', '' })
  if not ok then
    return false, why
  end
  return vim.deep_equal(sandbox({ 'b', 'a' }, function()
    vim.cmd('silent %!sort')
    return vim.tbl_map(vim.trim, text())
  end), { 'a', 'b' }), tr("'shell' が %s のとき失敗する"):format(vim.o.shell)
end)
for _, p in ipairs({
  { tr('netrw (フォルダを開く)'), 'loaded_netrwPlugin' }, { tr('対応する括弧の強調'), 'loaded_matchparen' },
  { tr('% の拡張 (matchit)'), 'loaded_matchit' }, { tr('.gz を開く (gzip)'), 'loaded_gzip' },
}) do
  check(tr('付属のプラグイン'), p[1], function()
    return vim.g[p[2]] ~= nil and vim.g[p[2]] ~= 0 or vim.fn.exists('g:' .. p[2]) == 1, tr('読み込まれていない')
  end)
end
check(tr('付属のプラグイン'), tr('スペルチェック'), function()
  return sandbox({ 'helllo' }, function()
    vim.wo.spell = true
    vim.bo.spelllang = 'en'
    return vim.fn.spellbadword('helllo')[1] == 'helllo'
  end), tr('結果が違う')
end)
