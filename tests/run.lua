-- リポジトリの中で: nvim -l tests/run.lua
-- わざと壊した tests/config/init.vim を調べ、判定が合っているかを見る。
local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h'))
local nvim = vim.env.TUNER_TEST_NVIM or vim.v.progpath
-- 設定の中で呼ぶ外部コマンドには、必ずある nvim を使う
vim.env.PATH = vim.fs.dirname(vim.v.progpath) .. (vim.fn.has('win32') == 1 and ';' or ':') .. vim.env.PATH
if vim.fn.has('win32') == 1 then
  vim.env.SHELL = nil -- Git Bash から動かすと 'shell' が bash になり、cmd.exe 用の標準の設定では動かない
end
local function start(...)
  return vim.system({ vim.v.progpath, '-l', root .. '/lua/neovim_doctor/cli.lua', '--nvim', nvim, '--no-color', '--lang', 'ja', '-u', root .. '/tests/config/init.vim', ... }, { text = true, timeout = 60000 })
end
-- 返事をしないシェルと、書き込みを記録するクリップボード
local clip = vim.fn.tempname()
vim.env.DOCTOR_TEST_CLIP = clip
local slow = vim.system({ vim.v.progpath, '-l', root .. '/lua/neovim_doctor/cli.lua', '--nvim', nvim, '--no-color', '--lang', 'ja', '-u', root .. '/tests/config/slow.vim', 'features' }, { text = true, timeout = 60000 })
local bash = vim.env.ProgramFiles and vim.env.ProgramFiles .. '/Git/usr/bin/bash.exe' or ''
bash = vim.fn.has('win32') == 1 and vim.uv.fs_stat(bash) and bash or nil
vim.env.DOCTOR_TEST_BASH = bash
local jobs = {
  slow = slow,
  sort = vim.system({ vim.v.progpath, '-l', root .. '/lua/neovim_doctor/cli.lua', '--nvim', nvim, '--no-color', '--lang', 'ja', '-u', root .. '/tests/config/sort.vim', 'features' }, { text = true, timeout = 60000 }),
  bash = bash and vim.system({ vim.v.progpath, '-l', root .. '/lua/neovim_doctor/cli.lua', '--nvim', nvim, '--no-color', '--lang', 'ja', '-u', root .. '/tests/config/bash.vim', 'features' }, { text = true, timeout = 60000 }),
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
for _, k in ipairs({ 'b', 'c', 'e', 'f', 'i', 'j', 'l', 'm', 'o', 'q', 'r' }) do
  has('broken', '✗ <Space>' .. k .. ' →')
end
for _, k in ipairs({ 'a', 'd', 'g', 'h', 'jj', 'k', 'n', 'p', 's', 't', 'u', 'v', 'x', 'y', 'z' }) do
  has('broken', '✗ <Space>' .. k .. ' →', false)
end
has('broken', '✗ :Prog')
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
has('feat', '✓ LSP: docfn_ok')
has('slow', '10 秒たっても終わらない')
if bash then
  has('bash', '✓ シェルの実行')
  has('bash', '✓ :r !')
end
has('slow', '✓ "ayy')
has('sort', '✓ シェルの実行')
has('sort', '✗ :%!')
has('sort', '10 秒たっても終わらない')
has('slow', '✓ クリップボード')
has('slow', '結果が違う', false)
if vim.uv.fs_stat(clip) then
  failed = failed + 1
  print('NG クリップボードを書き換えた: ' .. table.concat(vim.fn.readfile(clip), ' | ') .. '\n')
end
has('feat', 'no-such-server')
has('feat', 'docfn: gave up')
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
