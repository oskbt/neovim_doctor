--- Neovim の機能が使えるかを試す。素の Neovim でも同じことをして比べる。
--- 利用者のマップは実行しない。標準のままのときだけ、実際に動かす。
local H, tr, load = ...
local out = {}

---@param fn fun(): boolean|nil, string?  true=使える false=使えない nil=対象外
local function check(group, name, fn)
  local ok, res, note = pcall(fn)
  if not ok then
    res, note = false, vim.split(tostring(res), '\n')[1]
  end
  if res == true then
    note = nil
  end
  local at = #out + 1 -- 同じ見出しのものは続けて並べる
  for i, f in ipairs(out) do
    if f.group == group then
      at = i + 1
    end
  end
  table.insert(out, at, { group = group, name = name, ok = res, note = note, na = res == nil })
end

--- provider の確認は外のプログラムを起動し、返事がなければいつまでも待つ。
--- 別の Neovim にまとめて先に頼んでおき、決めた時間で打ち切る。
local LIMIT = 10000
local providers = {}
do
  local vars = {}
  for _, k in ipairs({ 'python3_host_prog', 'node_host_prog', 'ruby_host_prog', 'perl_host_prog', 'loaded_python3_provider', 'loaded_node_provider', 'loaded_ruby_provider', 'loaded_perl_provider' }) do
    vars[k] = vim.g[k]
  end
  local ask = {
    python3 = "vim.fn.has('python3') == 1", ruby = "vim.fn.has('ruby') == 1", perl = "vim.fn.has('perl') == 1",
    node = "vim.fn['provider#node#Prog']() ~= ''",
    -- g:clipboard があれば、外のプログラムを探さない
    clipboard = vim.g.clipboard == nil and "vim.fn['provider#clipboard#Executable']() ~= '' and vim.fn.has('clipboard') == 1" or nil,
  }
  for name, expr in pairs(ask) do
    local lua = ("for k, v in pairs(vim.json.decode(vim.env.NEOVIM_DOCTOR_VARS)) do vim.g[k] = v end local ok, r = pcall(function() return %s end) io.stdout:write(ok and r and 'provider-yes' or 'provider-no')"):format(expr)
    local ok, job = pcall(vim.system, { vim.v.progpath, '--clean', '--headless', '-n', '-i', 'NONE', '-c', 'lua ' .. lua, '-c', 'qa!' }, {
      text = true, env = { NEOVIM_DOCTOR_VARS = vim.json.encode(next(vars) and vars or vim.empty_dict()) },
    })
    providers[name] = ok and job or nil
  end
end
local started = vim.uv.hrtime()
---@param missing string 使えないときの説明
local function provider(name, missing)
  local job = providers[name]
  if not job then
    return false, missing
  end
  local left = LIMIT - (vim.uv.hrtime() - started) / 1e6
  local r = job:wait(math.max(math.floor(left), 1))
  local text = r and r.stdout or ''
  if not text:find('provider-', 1, true) then
    return false, (tr('確認するプログラムが %d 秒たっても終わらない')):format(LIMIT / 1000)
  end
  return text:find('provider-yes', 1, true) ~= nil, missing
end

--- 'shell' でコマンドを動かし、出力が want になるか。
--- :! や system() は返事を待ち続けるので、それを使う検査の前に、同じコマンドを時間を切って確かめる
local shell_results = {}
local function shell(cmd, want, input)
  shell_results[cmd] = shell_results[cmd] or { (function()
    local text = ''
    local function read(_, data)
      text = text .. table.concat(data, '\n')
    end
    local job = vim.fn.jobstart(cmd, { on_stdout = read })
    if input then
      vim.fn.chansend(job, input)
    end
    vim.fn.chanclose(job, 'stdin')
    local code = vim.fn.jobwait({ job }, LIMIT)[1]
    if code == -1 then
      vim.fn.jobstop(job)
      return false, (tr('確認するプログラムが %d 秒たっても終わらない')):format(LIMIT / 1000)
    end
    return code == 0 and vim.trim((text:gsub('%s+', ' '))) == want, (tr("'shell' が %s のとき失敗する")):format(vim.o.shell)
  end)() }
  return unpack(shell_results[cmd])
end

--- 使い捨てのバッファで `keys` を打った結果
local function edit(lines, keys, opts)
  opts = opts or {}
  local clipboard = vim.o.clipboard
  vim.o.clipboard = '' -- OS のクリップボードを書き換えない
  local buf = vim.api.nvim_create_buf(false, true)
  local win = vim.api.nvim_get_current_win()
  local before = vim.api.nvim_win_get_buf(win)
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, true, lines)
  if opts.commentstring then
    vim.bo[buf].commentstring = opts.commentstring
  end
  vim.bo[buf].undolevels = vim.bo[buf].undolevels -- 元に戻す単位をここで切る
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  local ok, err = pcall(vim.cmd, { cmd = 'normal', bang = not opts.remap, args = { vim.keycode(keys) } })
  local got = vim.api.nvim_buf_get_lines(buf, 0, -1, true)
  vim.api.nvim_win_set_buf(win, before)
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.o.clipboard = clipboard
  if not ok then
    error(err, 0)
  end
  return got
end

--- 標準のマップがそのまま残っているか
local function is_default(lhs, mode)
  local raw = H.raw(lhs)
  local def = H.defaults[mode .. raw]
  if not def then
    return nil, tr('この版の Neovim にはない')
  end
  local cur = H.get(lhs, mode)
  if not cur.lhs then
    return false, tr('標準の割り当てが消されている')
  end
  if cur.sid ~= def.sid or cur.lnum ~= def.lnum or cur.callback ~= def.callback then
    return 'replaced', (tr('%s は別のものに変えられている')):format(lhs)
  end
  return true
end

-- 編集 ------------------------------------------------------------------------
for _, t in ipairs({
  { 'dd p', tr('行の切り取りと貼り付け'), { 'a', 'b' }, 'ddp', { 'b', 'a' }, { 'd', 'p' } },
  { 'u', tr('元に戻す'), { 'abc' }, 'xu', { 'abc' }, { 'u' } },
  { '<C-r>', tr('やり直し'), { 'abc' }, 'xu<C-r>', { 'bc' }, { '<C-r>' } },
  { 'ciw', tr('テキストオブジェクト'), { 'foo bar' }, 'ciwX<Esc>', { 'X bar' }, { 'c' } },
  { '<C-a>', tr('数を増やす'), { '1' }, '<C-a>', { '2' }, { '<C-a>' } },
  { '@', tr('マクロの実行'), { 'abc' }, '@z', { 'c' }, { '@' } },
}) do
  check(tr('編集'), ('%s  %s'):format(t[1], t[2]), function()
    for _, k in ipairs(t[6]) do
      local m = H.get(k, 'n')
      if m.lhs then
        return 'replaced', (tr('%s が割り当て直されている')):format(k)
      end
    end
    local reg = vim.fn.getreginfo('z')
    vim.fn.setreg('z', 'xx')
    local got = edit(t[3], t[4])
    vim.fn.setreg('z', reg)
    return vim.deep_equal(got, t[5]), tr('結果が違う')
  end)
end
check(tr('編集'), tr('gcc  コメントの切り替え'), function()
  local ok, why = is_default('gcc', 'n')
  if ok ~= true then
    return ok, why
  end
  return edit({ 'x' }, 'gcc', { remap = true, commentstring = '# %s' })[1] == '# x', tr('結果が違う')
end)

do
  local changed = {} ---@type table<string,string>
  for name in pairs(vim.api.nvim_get_all_options_info()) do
    local ok, i = pcall(vim.api.nvim_get_option_info2, name, {})
    if ok and i.was_set then
      local v = vim.api.nvim_get_option_value(name, {})
      if tostring(v) ~= tostring(i.default) then
        changed[name] = tostring(v)
      end
    end
  end
  load('vimfeatures', H, tr, check, changed, shell)
end

-- 標準のキー ------------------------------------------------------------------
for _, t in ipairs({
  { 'grn', 'n', tr('名前の変更 (LSP)') }, { 'gra', 'n', tr('コードアクション (LSP)') }, { 'grr', 'n', tr('参照の一覧 (LSP)') },
  { 'gO', 'n', tr('文書の見出し一覧 (LSP)') }, { ']d', 'n', tr('次の診断へ') }, { '<C-W>d', 'n', tr('診断を開く') },
  { 'gx', 'n', tr('リンクやファイルを開く') }, { ']b', 'n', tr('次のバッファへ') }, { ']q', 'n', tr('次の quickfix へ') },
}) do
  check(tr('標準のキー'), ('%s  %s'):format(t[1], t[3]), function()
    return is_default(t[1], t[2])
  end)
end
check(tr('標準のキー'), tr('Q  マルチカーソル (0.13 から)'), function()
  if vim.fn.has('nvim-0.13') == 0 then
    return nil, tr('この版の Neovim にはない')
  end
  local def = H.defaults['nQ']
  if def then
    return is_default('Q', 'n')
  end
  return vim.fn.maparg('Q', 'n') == '' or 'replaced', tr('Q が割り当て直されている')
end)

-- 外とのやり取り --------------------------------------------------------------
check(tr('外とのやり取り'), tr('クリップボード (+ レジスタ)'), function()
  if vim.g.clipboard == nil then
    return provider('clipboard', tr('クリップボードを扱うツールがない'))
  end
  local ok, exe = pcall(vim.fn['provider#clipboard#Executable'])
  return ok and exe ~= '' and vim.fn.has('clipboard') == 1, tr('クリップボードを扱うツールがない')
end)
for _, p in ipairs({ { 'python3', 'Python 3' }, { 'node', 'Node.js' } }) do
  check(tr('外とのやり取り'), p[2] .. tr(' のプラグイン'), function()
    if p[1] == 'python3' then
      return provider('python3', tr('pynvim がないか、provider が無効'))
    end
    return provider('node', tr('npm の neovim パッケージがない'))
  end)
end
check(tr('外とのやり取り'), tr('シェルの実行 (:!, system())'), function()
  return shell('echo tuner', 'tuner')
end)
check(tr('外とのやり取り'), ':terminal', function()
  if vim.fn.has('win32') == 1 then
    return nil, tr('端末に直接表示しているときだけ試せる') -- cli.lua が代わりに試す
  end
  local buf = vim.api.nvim_create_buf(false, true)
  local job
  vim.api.nvim_buf_call(buf, function()
    job = vim.fn.jobstart(vim.fn.has('win32') == 1 and { 'cmd.exe', '/c', 'echo tuner' } or { 'echo', 'tuner' }, { term = true })
  end)
  local seen = vim.wait(4000, function()
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, true)):find('tuner') ~= nil
  end, 20)
  pcall(vim.fn.jobstop, job)
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
  return seen, tr('出力が表示されない')
end)
check(tr('外とのやり取り'), ':grep', function()
  local prg = vim.o.grepprg
  if prg == 'internal' then
    return true
  end
  local exe = prg:match('^"([^"]+)"') or prg:match('^%S+')
  return vim.fn.executable(exe) == 1, (tr("'grepprg' の %s がない")):format(exe)
end)

-- コードの支援 ----------------------------------------------------------------
check(tr('コードの支援'), tr('Tree-sitter の色付け (Lua)'), function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, true, { 'local x = 1' })
  local ok, err = pcall(function()
    local parser = vim.treesitter.get_parser(buf, 'lua')
    parser:parse()
    assert(vim.treesitter.query.get('lua', 'highlights'))
  end)
  vim.api.nvim_buf_delete(buf, { force = true })
  return ok, ok and nil or vim.split(tostring(err), '\n')[1]
end)
check(tr('コードの支援'), tr('構文の色付け'), function()
  return vim.g.syntax_on ~= nil or vim.fn.exists('syntax_on') == 1, tr(':syntax が無効')
end)
check(tr('コードの支援'), tr('ファイル種別の判定'), function()
  return vim.g.did_load_filetypes ~= nil and vim.filetype.match({ filename = 'a.py' }) == 'python', tr(':filetype が無効')
end)
--- cmd が関数のとき、サーバーを起動させずに、起動しようとしたコマンドだけを受け取る。
--- 起動をあきらめたときは、代わりにその理由を返す
local function lsp_command(config)
  local start, connect, log = vim.lsp.rpc.start, vim.lsp.rpc.connect, vim.lsp.log.error
  local got, why
  vim.lsp.rpc.start = function(cmd)
    got = got or cmd
    error('neovim_doctor')
  end
  vim.lsp.rpc.connect = function()
    error('neovim_doctor')
  end
  vim.lsp.log.error = function(...)
    why = why or table.concat(vim.tbl_map(tostring, { ... }), ' ')
  end
  config = vim.deepcopy(config)
  config.root_dir = vim.fn.getcwd() -- ふつうはファイルを開いたときに決まる
  pcall(config.cmd, {}, config)
  vim.lsp.rpc.start, vim.lsp.rpc.connect, vim.lsp.log.error = start, connect, log
  return got, why
end
if vim.lsp.config then
  local names = {}
  for name in pairs(vim.lsp._enabled_configs or {}) do
    names[#names + 1] = name
  end
  table.sort(names)
  for _, name in ipairs(names) do
    check(tr('コードの支援'), 'LSP: ' .. name, function()
      local c = vim.lsp.config[name]
      if not c then
        return false, tr('設定がない')
      end
      local cmd, why = c.cmd, nil
      if type(cmd) == 'function' then
        cmd, why = lsp_command(c)
      end
      if not cmd and why then
        return false, why
      end
      if type(cmd) ~= 'table' or type(cmd[1]) ~= 'string' then
        return nil, tr('cmd が関数なので調べられない')
      end
      return vim.fn.executable(cmd[1]) == 1, cmd[1] .. tr(' が PATH にない')
    end)
  end
end

-- 保存と表示 ------------------------------------------------------------------
check(tr('保存と表示'), tr('永続的な undo'), function()
  if not vim.o.undofile then
    return nil, tr("'undofile' が無効")
  end
  local dir = vim.fn.expand((vim.split(vim.o.undodir, ',')[1]:gsub('//+$', '')))
  return dir == '.' or vim.fn.filewritable(dir) == 2 or vim.fn.isdirectory(dir) == 0 and vim.o.undodir:find('nvim%-data') ~= nil, dir .. tr(' に書けない')
end)
check(tr('保存と表示'), tr('マウス'), function()
  return vim.o.mouse ~= '', tr("'mouse' が空")
end)
check(tr('保存と表示'), tr('カラースキーム'), function()
  local name = vim.g.colors_name
  if not name then
    return true
  end
  return #vim.api.nvim_get_runtime_file('colors/' .. name .. '.*', false) > 0, name .. tr(' が見つからない')
end)

-- 裏側 ------------------------------------------------------------------------
-- 機能はあっても、外のツールが揃っていないと動かないもの
local win = vim.fn.has('win32') == 1
local function exe(name)
  return vim.fn.executable(name) == 1
end
local function sh(cmd, timeout)
  local ok, r = pcall(function()
    return vim.system(cmd, { text = true }):wait(timeout or 8000)
  end)
  return ok and r or { code = -1, stdout = '', stderr = '' }
end
--- @param tools string[] どれか 1 つあればよい
local function needs(name, tools)
  check(tr('裏側'), name, function()
    return vim.iter(tools):any(exe), table.concat(tools, ' / ') .. tr(' が PATH にない')
  end)
end

check(tr('裏側'), ':connect ssh://', function()
  local script = vim.api.nvim_get_runtime_file('scripts/remote_ssh.sh', false)[1]
  if not script then
    return nil, tr('この版の Neovim にはない (0.13 から)')
  end
  local plugged = package.preload['vim.net._ssh'] ~= nil
  local crlf = vim.fn.readblob(script):find('\r\n') ~= nil
  if not win then
    if not exe('ssh') then
      return false, tr('ssh が PATH にない')
    end
    return not crlf, tr('同梱の remote_ssh.sh の改行が CRLF で、相手の sh で失敗する')
  end
  local wsl = tr('WSL はない')
  if exe('wsl.exe') then
    local r = sh({ 'wsl.exe', '-e', 'sh', '-c', 'command -v ssh >/dev/null && echo ssh; for t in python3 socat nc; do command -v $t >/dev/null && echo relay && break; done' }, 20000)
    local has_ssh, relay = r.stdout:find('ssh') ~= nil, r.stdout:find('relay') ~= nil
    wsl = r.code ~= 0 and not has_ssh and tr('WSL は動かない') or not has_ssh and tr('WSL に ssh がない')
      or not relay and tr('WSL に中継用の python3 / socat / nc がない') or nil
  end
  if plugged then
    return wsl == nil, wsl
  end
  local v = exe('ssh') and vim.trim(sh({ 'ssh', '-V' }).stderr):match('^[^,]+') or tr('ssh なし')
  return false, (tr('Windows の ssh (%s) には Neovim が対応していない%s。%s')):format(v, crlf and tr('。同梱の remote_ssh.sh も CRLF') or '', wsl or tr('WSL の ssh は揃っている'))
end)
check(tr('裏側'), ':make', function()
  local prg = vim.o.makeprg:match('^%S+')
  return exe(prg), (tr("'makeprg' の %s が PATH にない")):format(prg)
end)
check(tr('裏側'), ':Man', function()
  if vim.fn.exists(':Man') ~= 2 then
    return nil, tr(':Man がない')
  end
  return exe('man'), tr('man が PATH にない')
end)
check(tr('裏側'), tr('K (キーワードの説明)'), function()
  local prg = vim.o.keywordprg
  if prg == '' or prg:match('^:') then
    return true
  end
  return exe(prg:match('^%S+')), (tr("'keywordprg' の %s が PATH にない")):format(prg)
end)
check(tr('裏側'), tr("gq の整形 ('formatprg')"), function()
  if vim.o.formatprg == '' then
    return true
  end
  return exe(vim.o.formatprg:match('^%S+')), vim.o.formatprg .. tr(' が PATH にない')
end)
check(tr('裏側'), tr("スペルチェックの辞書 ('spelllang')"), function()
  for lang in vim.o.spelllang:gmatch('[^,]+') do
    if lang ~= 'cjk' and #vim.api.nvim_get_runtime_file(('spell/%s.*.spl'):format(lang:gsub('_.*', '')), false) == 0 then
      return false, lang .. tr(' の辞書がない')
    end
  end
  return true
end)
check(tr('裏側'), tr('リンクを開く (gx)'), function()
  if win or vim.fn.has('mac') == 1 then
    return true
  end
  return vim.iter({ 'xdg-open', 'wslview', 'explorer.exe', 'lemonade' }):any(exe), tr('xdg-open などがない')
end)
if vim.pack then
  needs(tr('vim.pack (プラグイン管理)'), { 'git' })
end
if vim.net and vim.net.request then
  needs(tr('vim.net.request (URL を開く)'), { 'curl' })
end
needs(tr('.gz のファイルを開く'), { 'gzip' })
needs(tr('.tar のファイルを開く'), { 'tar' })
needs(tr('.zip のファイルを開く'), win and { 'unzip', 'powershell', 'pwsh' } or { 'unzip' })
check(tr('裏側'), tr('Tree-sitter のパーサーを作る'), function()
  return exe('tree-sitter') and vim.iter({ 'cc', 'gcc', 'clang', 'cl', 'zig' }):any(exe), tr('tree-sitter CLI か C コンパイラが PATH にない')
end)
for _, p in ipairs({ { 'ruby', 'Ruby' }, { 'perl', 'Perl' } }) do
  check(tr('裏側'), (':%s'):format(p[1]), function()
    return provider(p[1], p[2] .. tr(' の provider がない'))
  end)
end

return out
