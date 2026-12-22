-- リポジトリの中で: nvim -l tests/run.lua
-- わざと壊した tests/config/init.vim を調べ、判定が合っているかを見る。
local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h'))
local nvim = vim.env.TUNER_TEST_NVIM or vim.v.progpath
local function start(...)
  return vim.system({ vim.v.progpath, '-l', root .. '/lua/nvimrc_tuner/cli.lua', '--nvim', nvim, '--no-color', '--lang', 'ja', '-u', root .. '/tests/config/init.vim', ... }, { text = true, timeout = 60000 })
end
local jobs = {
  all = start('-a'), Q = start('key', 'Q'), a = start('key', '<leader>a', '-m', 'n'), d = start('key', '<leader>d', '-m', 'n'), help = start('help', 'keys'),
  k = start('key', '<leader>k', '-m', 'n'), none = start('key', '<leader>0', '-m', 'n'), guard = start('command', 'Guard'), func = start('function', 'here#typo'),
  brace = start('key', '{leader}a', '-m', 'n'),
  file = start('key', '<leader>d', '-m', 'n', '-f', root .. '/tests/x.tunertest'), feat = start('features'), opt = start('options'), au = start('autocmds'),
}
local out = {}
for name, j in pairs(jobs) do
  local r = j:wait()
  out[name] = r.stdout:gsub('\r', '') .. r.stderr
  if r.code == 2 then
    print(name .. ': ' .. out[name] .. '\n')
  end
end
local failed = 0
local function has(name, text, want)
  if (out[name]:find(text, 1, true) ~= nil) ~= (want ~= false) then
    failed = failed + 1
    print(('NG %s: %s「%s」\n'):format(name, want == false and '余計な' or '見つからない ', text))
  end
end
local broken = out.all:match('■ 使えない  .-\n\n') or ''
out.broken = broken
for _, k in ipairs({ 'b', 'c', 'e', 'f', 'g', 'i', 'j', 'l', 'm', 'o', 'q', 'r' }) do
  has('broken', '✗ <Space>' .. k .. ' →')
end
for _, k in ipairs({ 'a', 'd', 'h', 'jj', 'k', 'n', 'p', 's', 't', 'u', 'v', 'x', 'y', 'z' }) do
  has('broken', '✗ <Space>' .. k .. ' →', false)
end
has('broken', '✗ :Prog')
has('broken', 'noremap なので <Plug>')
has('broken', '-bar がないので')
has('all', '! <Space>n')
has('all', ':NotUsed', false)
has('all', '■ 定義されたが、今は割り当てがない  1 件')
has('all', '■ 起動時のエラー', false)
has('all', '<Space>j (ノーマル)  続き: <Space>jj')
has('brace', '✓ 使える')
has('Q', '✗ 使えない')
has('Q', 'init.vim:3  gq')
has('Q', ':NoSuchCommand<CR>  ← 今効いている')
has('a', '✓ 使える')
has('d', '✓ 使える')
has('k', 'init.vim:46  :Good<CR>')
has('k', ':wq<CR>')
has('k', ':Good<CR>  ← 今効いている')
has('none', '割り当てなし')
has('guard', '✓ 使える')
has('func', '定義が見つからない')
has('file', 'このバッファだけの割り当て')
has('file', '隠れている全体の割り当て')
has('help', '先に z → <C-Q> が動く')
has('help', '先に c →', false)
has('feat', 'gcc  コメントの切り替え')
has('feat', '↺ v  選択して削除')
has('feat', '標準と動きが違う: selection=exclusive')
has('feat', '結果が違う', false)
has('opt', '✗ wildmenu=false')
has('opt', "'ignorecase' が無効なので効かない")
has('opt', '✗ omnifunc=here#typo')
has('opt', 'nocompatible')
has('opt', '  shiftwidth\n      ' .. root:gsub(vim.pesc(vim.fs.normalize('~')), '~') .. '/tests/config/init.vim:81  shiftwidth=2\n    → ')
has('opt', '  whichwrap\n', false)
has('au', '✗ User TunerA')
has('au', 'TunerC', false)
has('au', '2 回  User TunerB')
has('all', '✗ User TunerA')
has('all', '✗ omnifunc')
print(failed == 0 and 'ok\n' or failed .. ' 件失敗\n')
os.exit(failed == 0 and 0 or 1)
