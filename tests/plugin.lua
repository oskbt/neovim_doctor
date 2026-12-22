-- リポジトリの中で: nvim -l tests/plugin.lua
local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h'))
-- 訳の抜けがないか
local en = dofile(root .. '/lua/neovim_doctor/i18n.lua').EN
local used = {}
for _, f in ipairs(vim.fn.glob(root .. '/lua/neovim_doctor/*.lua', true, true)) do
  local text = table.concat(vim.fn.readfile(f), '\n')
  for q, s in text:gmatch('%f[%w]tr%(([\'"])(.-)%1%)') do
    s = assert(loadstring('return ' .. q .. s .. q))()
    used[s] = true
    assert(en[s], '英語がない: ' .. s)
    local _, a = s:gsub('%%[%-%d]*[sd]', '')
    local _, b = en[s]:gsub('%%[%-%d]*[sd]', '')
    assert(a == b, '書式の数が違う: ' .. s)
  end
end
assert(vim.tbl_count(used) > 100)
for s in pairs(en) do
  assert(used[s], '使われていない訳: ' .. s)
end

vim.opt.runtimepath:prepend(root)
vim.cmd('source ' .. root .. '/plugin/neovim_doctor.lua')
assert(vim.deep_equal(vim.fn.getcompletion('NeovimDoctor h', 'cmdline'), { 'help' }))
assert(vim.deep_equal(vim.fn.getcompletion('NeovimDoctor help o', 'cmdline'), { 'options' }))
local function run(args)
  vim.cmd('NeovimDoctor ' .. args .. ' -u ' .. root .. '/tests/config/init.vim')
  local buf = vim.api.nvim_get_current_buf()
  local text
  assert(vim.wait(30000, function()
    text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, true), '\n')
    return text:find('^Neovim ') ~= nil
  end, 50), text)
  assert(not text:find('\27'), '色の指定が残っている')
  return text, buf
end
vim.cmd('edit ' .. root .. '/tests/x.lua')
vim.g.neovim_doctor_lang = 'en'
local text = run('key <leader>b -m n')
assert(text:find('✗ broken', 1, true) and text:find('not defined', 1, true), text)
vim.g.neovim_doctor_lang = 'ja'
local buf
text, buf = run('key Q -m n')
assert(text:find('✗ 使えない', 1, true), text)
assert(#vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, {}) > 0, '色がない')
assert(#vim.api.nvim_list_wins() == 2, '結果のウィンドウは 1 つだけ')
-- 場所へ飛ぶ
vim.fn.search('init.vim:4')
vim.cmd('normal ' .. vim.keycode('<CR>'))
assert(vim.api.nvim_buf_get_name(0):find('init.vim', 1, true), vim.api.nvim_buf_get_name(0))
assert(vim.api.nvim_win_get_cursor(0)[1] == 4)
print('ok\n')
