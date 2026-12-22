--- 入り口。`nvim -l cli.lua …` で動く。
local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h'))

local i18n = assert(loadfile(root .. '/lua/neovim_doctor/i18n.lua'))()
local lang = i18n.lang()
for i, a in ipairs(arg) do
  if a == '--lang' then
    lang = i18n.lang(arg[i + 1])
  end
end
local tr = i18n.tr(lang)

local USAGE = {}
USAGE.ja = [[
使い方: neovim_doctor [命令] [オプション]

  (なし)            設定全体を調べ、問題のあるものを並べる
  key <キー>        そのキーを押すと何が起きるかをたどる     例: neovim_doctor key "<leader>f"
                    < > の代わりに { } でも書ける          例: neovim_doctor key "{C-n}"
  command <名前>    コマンドの先をたどる                     例: neovim_doctor command Files
  function <名前>   関数の先をたどる                         例: neovim_doctor function foo#bar
  options           オプションが、どこで何に変えられ、そのとおりに効くかを調べる
  autocmds          autocmd の呼び先と、二重の登録を調べる
  features          Neovim の機能と、その裏側 (外部ツール) が使えるかを試す
  help [種類]       :help に載っている項目を全部調べる
                    種類: keys commands functions options events lua api
  ssh <ホスト>      :connect ssh:// に使う ssh で、実際にそのホストへ入れるか試す

オプション:
  -m, --mode <n|x|s|o|i|c|t>  key で調べるモード (続けて書ける。例: -m nx)
  -f, --file <ファイル>       このファイルを開いた状態で調べる (ファイル種別ごとのマップも見える)
  -u <vimrc>                  この設定を使う
  -a, --all                   プラグイン自身の問題や、一覧の省略した分も出す
      --nvim <パス>           調べる Neovim (既定: このツールを動かしている Neovim)
      --settle <ミリ秒>       起動後に遅延読み込みを待つ時間 (既定: 300)
      --timeout <秒>          設定の読み込みを待つ時間 (既定: 60)
      --lang <ja|en>          表示の言語 (既定: Neovim の表示言語)
      --no-color              色を付けない

設定は実際に読み込みますが、割り当ての中身は実行しません。
終了コード: 0 = 問題なし、1 = 使えないものがある、2 = 調べられなかった]]
USAGE.en = [[
Usage: neovim_doctor [command] [options]

  (none)            check the whole config and list what has problems
  key <key>         follow what happens when a key is pressed   e.g. neovim_doctor key "<leader>f"
                    { } can be written for < >                  e.g. neovim_doctor key "{C-n}"
  command <name>    follow a command                            e.g. neovim_doctor command Files
  function <name>   follow a function                           e.g. neovim_doctor function foo#bar
  options           show which options are changed where, and whether they take effect
  autocmds          check what autocommands call, and duplicate ones
  features          try Neovim features and the external tools behind them
  help [kind]       check everything documented in :help
                    kinds: keys commands functions options events lua api
  ssh <host>        try to log in to a host with the ssh that :connect ssh:// uses

Options:
  -m, --mode <n|x|s|o|i|c|t>  modes for key (several at once: -m nx)
  -f, --file <file>           check with this file open (shows filetype-specific mappings)
  -u <vimrc>                  use this config
  -a, --all                   also show problems inside plugins, and full lists
      --nvim <path>           Neovim to check (default: the one that runs this tool)
      --settle <ms>           time to wait for lazy loading after startup (default: 300)
      --timeout <seconds>     time to wait for the config to load (default: 60)
      --lang <ja|en>          language (default: the language of Neovim)
      --no-color              no colors

The config is really loaded, but what the mappings do is not run.
Exit status: 0 = no problems, 1 = something is broken, 2 = could not check]]

local function die(msg)
  io.stderr:write('neovim_doctor: ' .. msg .. '\n')
  os.exit(2)
end

local o = { what = 'all', settle = 300, timeout = 60, nvim = vim.v.progpath, color = not vim.env.NO_COLOR and vim.uv.guess_handle(1) == 'tty' }
do
  local pos, i = {}, 1
  local function value(name)
    i = i + 1
    return arg[i] or die(name .. tr(' に値がない'))
  end
  while i <= #arg do
    local a = arg[i]
    if a == '-h' or a == '--help' then
      print(USAGE[lang] .. '\n')
      os.exit(0)
    elseif a == '-m' or a == '--mode' then
      o.modes = {}
      for c in value(a):gsub('v', 'xs'):gmatch('.') do
        if not c:match('[nxsoict]') then
          die(tr('知らないモード: ') .. c)
        end
        table.insert(o.modes, c)
      end
    elseif a == '-f' or a == '--file' then
      o.file = vim.fn.fnamemodify(value(a), ':p')
    elseif a == '-u' then
      o.vimrc = vim.fs.normalize(vim.fn.fnamemodify(value(a), ':p'))
    elseif a == '-a' or a == '--all' then
      o.all = true
    elseif a == '--nvim' then
      o.nvim = value(a)
    elseif a == '--settle' or a == '--timeout' then
      o[a:sub(3)] = tonumber(value(a)) or die(a .. tr(' は数で書く'))
    elseif a == '--lang' then
      value(a)
    elseif a == '--color' then
      o.color = true
    elseif a == '--no-color' then
      o.color = false
    elseif a:match('^%-%-?%a') and not pos[1] then
      die(tr('知らないオプション: ') .. a .. tr(' (--help で使い方)'))
    else
      pos[#pos + 1] = a
    end
    i = i + 1
  end
  if pos[1] then
    local names = { key = 'key', command = 'command', cmd = 'command', ['function'] = 'function', func = 'function', features = 'features', help = 'help', ssh = 'ssh', options = 'options', autocmds = 'autocmds' }
    o.what = names[pos[1]] or die(tr('知らない命令: ') .. pos[1] .. tr(' (--help で使い方)'))
    if o.what == 'help' then
      o.arg = pos[2]
    elseif o.what == 'key' or o.what == 'command' or o.what == 'function' or o.what == 'ssh' then
      o.arg = pos[2] or die(pos[1] .. tr(' に調べるものを書く'))
      if o.what == 'key' then
        -- < と > はシェルで特別な意味を持つので、{leader}f とも書ける
        o.arg = o.arg:gsub('{(%a[%w%-]+)}', '<%1>')
      end
    end
  end
end
if vim.fn.executable(o.nvim) == 0 then
  die(tr('Neovim が見つからない: ') .. o.nvim)
end

--------------------------------------------------------------------------------
-- 対象の Neovim を動かす

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, 'p')

local function environment(extra)
  local env = vim.fn.environ()
  -- このツールを動かしている Neovim のものを引き継がせない
  for _, k in ipairs({ 'VIMRUNTIME', 'VIM', 'MYVIMRC', 'NVIM', 'NVIM_LISTEN_ADDRESS' }) do
    env[k] = nil
  end
  return vim.tbl_extend('force', env, extra)
end

local function launch(name, clean, what)
  local req = {
    out = tmp .. '/' .. name .. '.out', profile = tmp .. '/' .. name .. '.prof',
    lang = lang, what = what, arg = o.arg, vimrc = not clean and o.vimrc or nil, modes = o.modes, settle = clean and 0 or o.settle,
  }
  local f = assert(io.open(tmp .. '/' .. name .. '.req', 'wb'))
  f:write(vim.mpack.encode(req))
  f:close()
  local cmd = { o.nvim, '--headless', '-n', '-i', 'NONE', '--cmd', 'lua dofile(vim.env.NEOVIM_DOCTOR_ROOT .. "/lua/neovim_doctor/probe.lua")' }
  if clean then
    table.insert(cmd, '--clean')
  elseif o.vimrc then
    vim.list_extend(cmd, { '-u', o.vimrc })
  end
  if o.file and not clean then
    table.insert(cmd, '-R')
    table.insert(cmd, o.file)
  end
  local ok, job = pcall(vim.system, cmd, {
    env = environment({ NEOVIM_DOCTOR_ROOT = root, NEOVIM_DOCTOR_REQ = tmp .. '/' .. name .. '.req' }),
    clear_env = true, text = true, timeout = o.timeout * 1000,
  })
  if not ok then
    die(tostring(job))
  end
  return function()
    local r = job:wait(o.timeout * 1000 + 3000) -- 孫のプロセスが出力をつかんだままでも、ここで打ち切る
    local fh = io.open(req.out, 'rb')
    if not fh then
      return nil, r
    end
    local data = fh:read('*a')
    fh:close()
    return vim.mpack.decode(data), r
  end
end

if o.what == 'ssh' then
  -- :connect ssh:// と同じく、何も尋ねない接続で試す
  local host, port = o.arg:gsub('^ssh://', ''):match('^([^:/]+):?(%d*)')
  if not host or host:sub(1, 1) == '-' then
    die(tr('ホストの書き方が違う: ') .. o.arg)
  end
  local bad = 0
  for _, t in ipairs({ { 'ssh', { 'ssh' } }, { tr('WSL の ssh'), { 'wsl.exe', '--cd', '~', '-e', 'ssh' } } }) do
    if vim.fn.executable(t[2][1]) == 1 then
      local cmd = vim.list_extend(vim.deepcopy(t[2]), { '-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8' })
      if port ~= '' then
        vim.list_extend(cmd, { '-p', port })
      end
      local r = vim.system(vim.list_extend(cmd, { '--', host, 'uname -s && uname -m' }), { text = true, timeout = 25000 }):wait()
      local ok = r.code == 0
      bad = bad + (ok and 0 or 1)
      local raw = (ok and r.stdout or r.stderr) or ''
      -- Windows の ssh は、日本語を \202 のような番号で出す
      raw = raw:gsub('\\(%d%d%d)', function(n)
        return string.char(tonumber(n, 8) % 256)
      end)
      if t[1] == 'ssh' and vim.fn.has('win32') == 1 and vim.iconv(raw, 'cp932', 'utf-8') then
        raw = vim.iconv(raw, 'cp932', 'utf-8') or raw -- Windows の ssh は OS の文字コードで話す
      end
      local text = vim.trim((raw):gsub('%z', ''):gsub('%s*\n%s*', ' '))
      print(('%s %s  %s\n'):format(ok and '✓' or '✗', t[1], text ~= '' and text or tr('応答なし')))
    end
  end
  os.exit(bad == 0 and 0 or 1)
end

if vim.uv.guess_handle(2) == 'tty' then
  io.stderr:write(tr('設定を読み込んで調べています…\r'))
end
local features = o.what == 'all' or o.what == 'features'
local wait_user = launch('user', false, o.what)
local wait_clean = features and launch('clean', true, 'features')
local res, run = wait_user()
local base = wait_clean and wait_clean()
vim.fn.delete(tmp, 'rf')
if not res then
  local why = run.code == 124 and (tr('設定の読み込みが %d 秒で終わらなかった (--timeout で延ばせる)')):format(o.timeout) or tr('設定の読み込みの途中で Neovim が終わった')
  die(why .. '\n' .. vim.trim(run.stderr or ''))
elseif res.error then
  die(tr('調べている途中のエラー\n') .. res.error)
end

-- Windows の :terminal は、端末につながった Neovim でしか試せない。
if features and vim.fn.has('win32') == 1 and o.nvim == vim.v.progpath
  and vim.iter({ 0, 1, 2 }):all(function(fd) return vim.uv.guess_handle(fd) == 'tty' end) then
  local term = vim.api.nvim_create_buf(false, true)
  local job = vim.api.nvim_buf_call(term, function()
    return vim.fn.jobstart({ 'cmd.exe', '/c', 'echo tuner' }, { term = true })
  end)
  local seen = vim.wait(4000, function()
    return table.concat(vim.api.nvim_buf_get_lines(term, 0, -1, true)):find('tuner') ~= nil
  end, 20)
  vim.fn.jobstop(job)
  for _, f in ipairs(res.features) do
    if f.name == ':terminal' then
      f.na, f.ok, f.note = false, seen, not seen and tr('出力が表示されない') or nil
    end
  end
end

--------------------------------------------------------------------------------
-- 表示

local COLORS = { red = '31', green = '32', yellow = '33', cyan = '36', dim = '2', bold = '1' }
local function c(name, s)
  return o.color and ('\27[%sm%s\27[0m'):format(COLORS[name], s) or s
end
local MARK = { ok = c('green', '✓'), warn = c('yellow', '!'), broken = c('red', '✗'), unknown = c('cyan', '?') }
local MODE = { n = tr('ノーマル'), x = tr('ビジュアル'), s = tr('選択'), o = tr('オペレータ待ち'), i = tr('挿入'), c = tr('コマンドライン'), t = tr('端末') }
local buf = {}
local function put(s)
  buf[#buf + 1] = s or ''
end
local function loc(x)
  if not x.file or x.file == '' then
    return ''
  end
  local f = x.file
  if vim.startswith(f:lower(), res.home:lower() .. '/') then
    f = '~' .. f:sub(#res.home + 1)
  end
  return x.lnum and x.lnum > 0 and (f .. ':' .. x.lnum) or f
end
local function clip(s, w)
  s = s:gsub('[%c]', ' ')
  if vim.fn.strdisplaywidth(s) <= w then
    return s
  end
  return vim.fn.strcharpart(s, 0, vim.fn.strchars(vim.fn.matchstr(s, ('\\%%<%dv.*\\%%<%dv'):format(w, w)))) .. '…'
end
local function pad(s, w)
  return s .. (' '):rep(w - vim.fn.strdisplaywidth(s))
end
local function modes(list)
  return table.concat(vim.iter(list):map(function(m) return MODE[m] end):totable(), tr('・'))
end

local RANK = { ok = 0, unknown = 1, warn = 2, broken = 3 }
local function worst(n)
  local w = n.status
  for _, ch in ipairs(n.children or {}) do
    local s = worst(ch)
    w = RANK[s] > RANK[w] and s or w
  end
  return w
end

local KIND = { map = 'map', command = 'command', ['function'] = 'function', lua = 'lua' }
local function tree(n, indent, last)
  local lead = indent == '' and '  ' or indent .. (last and '└ ' or '├ ')
  put(lead .. MARK[n.status] .. ' ' .. pad(KIND[n.kind] or n.kind, 8) .. ' ' .. clip(n.text, 90))
  local under = (indent == '' and '  ' or indent .. (last and '  ' or '│ ')) .. '           '
  local where = loc(n)
  if where ~= '' then
    put(under .. c('dim', where))
  end
  if n.note then
    put(under .. (n.status == 'ok' and n.note or c(n.status == 'broken' and 'red' or 'yellow', n.note)))
  end
  for i, ch in ipairs(n.children or {}) do
    tree(ch, indent == '' and '    ' or indent .. (last and '  ' or '│ '), i == #n.children)
  end
end

local LABEL = {
  ok = c('green', tr('✓ 使える')), warn = c('yellow', tr('! 使えないことがある')),
  broken = c('red', tr('✗ 使えない')), unknown = c('cyan', tr('? 途中から先は分からない')),
}
local failed = false

local function key_view(r)
  local n = r.current
  local w = n and worst(n)
  local verdict
  if n and n.nop then
    verdict = c('yellow', tr('– 無効にしてある'))
  elseif n then
    verdict = LABEL[w]
    failed = failed or w == 'broken'
  elseif #r.events > 0 then
    verdict = c('yellow', tr('– 定義されたが、今は割り当てがない'))
  elseif r.builtin then
    verdict = c('green', tr('✓ 標準の機能のまま'))
  else
    verdict = c('dim', tr('– 割り当てなし'))
  end
  put(c('bold', ('%s (%s)'):format(r.lhs, r.mode_name)) .. '  ' .. verdict)
  if n then
    tree(n, '')
    if r.is_local then
      put(tr('    このバッファだけの割り当て'))
    end
  end
  if r.hidden then
    put(c('yellow', tr('  隠れている全体の割り当て')))
    tree(r.hidden, '')
  end
  if n and not n.default then
    if r.default then
      put(tr('  Neovim の標準の割り当てを置き換えている: ') .. clip(r.default.desc or r.default.rhs, 80))
    elseif r.builtin then
      put(tr('  元からある機能を置き換えている: ') .. r.builtin.key .. '  ' .. clip(r.builtin.desc, 70))
    end
  elseif not n and r.builtin then
    put('  ' .. r.builtin.key .. '  ' .. clip(r.builtin.desc, 80))
  end
  local evs = r.events
  if #evs > 1 or #evs == 1 and (not n or evs[1].buffer) then
    put(tr('  定義の履歴 (読み込んだ順)'))
    for _, e in ipairs(evs) do
      local cur = n and e.op == 'map' and loc(e) == loc(n) and c('green', tr('  ← 今効いている')) or ''
      local text = e.op == 'unmap' and c('yellow', tr('削除')) or clip(e.rhs, 60)
      put(('    %s  %s%s%s'):format(c('dim', loc(e)), text, e.buffer and tr(' (バッファ専用)') or '', cur))
    end
  end
  if n and #r.waits > 0 and not r.nowait then
    put(c('yellow', tr('  続きのある割り当てがあるので、次のキーを待ってから動く: ')) .. clip(table.concat(r.waits, ' '), 80))
  end
  if #r.partial > 0 then
    put(c('yellow', tr('  途中の割り当てが <nowait> なので、ここまで届かない: ')) .. table.concat(r.partial, ' '))
  end
  if r.terminal and n then
    put('  ' .. r.terminal)
  end
  put()
end

local function section(title, count)
  put(c('bold', ('■ %s'):format(title)) .. (count and (tr('  %d 件')):format(count) or ''))
end

local LIMIT = 15
local function limited(list, fn)
  for i, x in ipairs(list) do
    if i > LIMIT and not o.all then
      put(c('dim', (tr('  ほか %d 件 (-a で全部出す)')):format(#list - LIMIT)))
      break
    end
    fn(x)
  end
  put()
end

local function item_view(x, title)
  local q = x.culprit
  put(('  %s %s'):format(MARK[x.worst], title))
  put('      ' .. c('dim', loc(x.node)))
  local same = q.text == x.node.text
  put('      ' .. (same and '' or clip(q.text, 70) .. '  … ') .. c(x.worst == 'broken' and 'red' or 'yellow', q.note or ''))
end

local function features_view()
  section(tr('Neovim の機能'))
  local clean = {}
  for _, f in ipairs(base and base.features or {}) do
    clean[f.name] = f
  end
  local group
  for _, f in ipairs(res.features) do
    if f.group ~= group then
      group = f.group
      put('  ' .. c('dim', group))
    end
    local b = clean[f.name]
    local mark, note
    if f.na then
      mark, note = c('dim', '–'), f.note
    elseif f.ok == 'replaced' then
      mark, note = c('cyan', '↺'), f.note
    elseif f.ok then
      mark = MARK.ok
      note = b and not b.ok and not b.na and tr('設定が補っている') or nil
    else
      mark = MARK.broken
      note = f.note or ''
      if b and b.ok then
        note = note .. c('yellow', tr('  ← 設定が原因 (素の Neovim では使える)'))
      end
    end
    put(('    %s %s%s'):format(mark, pad(f.name, 38), note and ' ' .. note or ''))
  end
  put()
end

local function options_view(brief)
  local r = res.options
  local function mine(list)
    return o.all and list or vim.iter(list):filter(function(x) return x.owner == 'user' end):totable()
  end
  local problems = mine(r.problems)
  if #problems > 0 then
    section(tr('期待どおりに効かないかもしれないオプション'), #problems)
    limited(problems, function(x)
      failed = failed or x.level == 'broken'
      put(('  %s %s=%s'):format(MARK[x.level], x.name, clip(x.value, 60)))
      put('      ' .. x.note .. '  ' .. c('dim', loc(x)))
    end)
  end
  if #r.missing > 0 then
    section(tr('この Neovim では何も起きないオプション'), #r.missing)
    limited(r.missing, function(x)
      put(('  %s  %s'):format(pad(clip(x.text, 30), 32), c('dim', loc(x))))
    end)
  end
  if #r.overridden > 0 then
    section(tr('何度も設定しているオプション'), #r.overridden)
    limited(r.overridden, function(x)
      put('  ' .. x.name)
      for _, e in ipairs(x.events) do
        put(('    %s %s  %s'):format(loc(e) == loc(x.current) and c('green', '→') or ' ', c('dim', loc(e)), clip(e.text, 60)))
      end
    end)
  end
  if not brief then
    section(tr('標準から変えているオプション'), #r.changed)
    for _, x in ipairs(r.changed) do
      put(('  %s = %s  (%s %s)'):format(x.name, clip(x.value, 60), tr('標準'), clip(x.default, 40)))
      put('      ' .. c('dim', x.file and loc(x) or tr('Neovim が起動時に設定')))
    end
    put()
    if r.same > 0 then
      put(tr('標準と同じ値を設定しているオプション %d (書かなくても同じ)'):format(r.same))
    end
  end
end

local function autocmds_view()
  local r = res.autocmds
  local broken = vim.iter(r.broken):filter(function(x) return o.all or x.owner == 'user' end):totable()
  local doubled = vim.iter(r.doubled):filter(function(x) return o.all or x.owner == 'user' end):totable()
  if #broken > 0 then
    section(tr('呼び先に問題のある autocmd'), #broken)
    limited(broken, function(x)
      failed = failed or x.worst == 'broken'
      put(('  %s %s %s  %s'):format(MARK[x.worst], clip(table.concat(x.events, ','), 40), x.pattern, clip(x.cmd, 60)))
      put('      ' .. c('dim', loc(x)))
      put('      ' .. clip(x.culprit.text, 60) .. '  … ' .. (x.culprit.note or ''))
    end)
  end
  if #doubled > 0 then
    section(tr('同じ autocmd が重なっていて、そのたびに何度も動く'), #doubled)
    limited(doubled, function(x)
      put(('  %s  %s'):format(tr('%d 回'):format(x.times), clip(table.concat(x.events, ',') .. ' ' .. x.pattern .. '  ' .. x.cmd, 80)))
      for _, p in ipairs(x.places) do
        put('      ' .. c('dim', loc(p)))
      end
    end)
  end
  return #broken + #doubled
end

local HELP = {
  { 'keys', tr('キー') }, { 'commands', tr('コマンド') }, { 'functions', tr('関数') }, { 'options', tr('オプション') },
  { 'events', tr('イベント') }, { 'lua', tr('Lua の関数') }, { 'api', 'API' },
}
local STATE = {
  ok = { MARK.ok, '' }, missing = { c('dim', '–'), tr('この Neovim にはない') }, replaced = { c('cyan', '↺'), tr('置き換え') },
  broken = { MARK.broken, tr('置き換えた先が使えない') }, blocked = { MARK.broken, tr('途中のキーが割り当て済みで届かない') },
}

--- :help に載っている項目のまとめ。`brief` なら件数だけ
local function help_view(brief)
  section(tr(':help に載っている項目'))
  for _, h in ipairs(HELP) do
    local list = res.help[h[1]]
    if list then
      local n = { ok = 0, missing = 0, replaced = 0, broken = 0, blocked = 0 }
      for _, x in ipairs(list) do
        n[x.state] = n[x.state] + 1
      end
      put((tr('  %s 使える %4d / %4d%s%s%s%s')):format(pad(h[2], 12), n.ok, #list,
        n.replaced > 0 and (tr('  置き換え %d')):format(n.replaced) or '',
        n.broken > 0 and c('red', (tr('  置き換えた先が使えない %d')):format(n.broken)) or '',
        n.blocked > 0 and c('red', (tr('  届かない %d')):format(n.blocked)) or '',
        n.missing > 0 and (tr('  この Neovim にはない %d')):format(n.missing) or ''))
    end
  end
  if brief then
    put(c('dim', tr('  内訳は neovim_doctor help')))
    put()
    return
  end
  put()
  for _, h in ipairs(HELP) do
    local list = vim.iter(res.help[h[1]] or {}):filter(function(x) return o.all or x.state ~= 'ok' end):totable()
    if #list > 0 then
      section(h[2], #list)
      for _, x in ipairs(list) do
        put(('  %s %s %s'):format(STATE[x.state][1], pad(clip((x.mode and '(' .. MODE[x.mode] .. ') ' or '') .. x.name, 40), 42), clip(x.desc or '', 60)))
        if x.state ~= 'ok' and (x.state ~= 'missing' or x.note) then
          put('      ' .. (x.note and clip(x.note, 80) or STATE[x.state][2]) .. '  ' .. c('dim', loc(x)))
        end
      end
      put()
    end
  end
end

put(c('dim', (tr('Neovim %s  設定: %s  (読み込んだファイル %d)')):format(res.version, res.vimrc ~= '' and loc({ file = res.vimrc }) or tr('なし'), res.sources)))
put()
if o.what == 'key' then
  if #res.keys == 0 then
    put(o.arg .. tr(' にはどのモードでも割り当てがない'))
  end
  for _, r in ipairs(res.keys) do
    key_view(r)
  end
elseif o.what == 'command' or o.what == 'function' then
  put(c('bold', o.arg) .. '  ' .. LABEL[worst(res.node)])
  failed = worst(res.node) == 'broken'
  tree(res.node, '')
  put()
elseif o.what == 'all' then
  local rep = res.report
  local function mine(list)
    return o.all and list or vim.iter(list):filter(function(x) return x.owner ~= 'plugin' and x.owner ~= 'nvim' end):totable()
  end
  local all = vim.list_extend(vim.deepcopy(rep.broken), rep.commands)
  local shown = vim.list_extend(vim.deepcopy(mine(rep.broken)), mine(rep.commands))
  for _, kind in ipairs({ { 'broken', tr('使えない') }, { 'warn', tr('使えないことがある') } }) do
    local list = vim.iter(shown):filter(function(x) return x.worst == kind[1] end):totable()
    failed = failed or kind[1] == 'broken' and #list > 0
    if #list > 0 then
      section(kind[2], #list)
      limited(list, function(x)
        item_view(x, x.modes and ('%s (%s)'):format(clip(x.node.text, 80), modes(x.modes)) or clip(x.node.text, 90))
      end)
    end
  end
  if #all > #shown then
    put(c('dim', (tr('プラグイン自身の問題 %d 件は省いた (-a で出す)')):format(#all - #shown)))
    put()
  end
  if #rep.shadowed > 0 then
    section(tr('あとの定義に上書きされている'), #rep.shadowed)
    limited(rep.shadowed, function(x)
      put(('  %s (%s)'):format(x.lhs, modes(x.modes)))
      local cur = x.current and loc(x.current)
      for _, e in ipairs(x.events) do
        local win = loc(e) == cur
        put(('    %s %s  %s'):format(win and c('green', '→') or ' ', c('dim', loc(e)), clip(e.rhs, 60)))
      end
    end)
  end
  if #rep.gone > 0 then
    section(tr('定義されたが、今は割り当てがない'), #rep.gone)
    limited(rep.gone, function(x)
      put(('  %s (%s)'):format(x.lhs, MODE[x.mode]))
      for _, e in ipairs(x.events) do
        put(('      %s  %s'):format(c('dim', loc(e)), e.op == 'unmap' and c('yellow', tr('削除')) or clip(e.rhs, 60)))
      end
    end)
  end
  if #rep.waits > 0 then
    section(tr('続きのあるキーがあるので、少し待ってから動く'), #rep.waits)
    limited(rep.waits, function(x)
      put((tr('  %s (%s)  続き: %s')):format(x.lhs, MODE[x.mode], clip(table.concat(x.longer, ' '), 50)))
      put('      ' .. c('dim', loc(x)))
    end)
  end
  if #res.twice > 0 then
    section(tr('何度も読み込まれている設定ファイル'), #res.twice)
    limited(res.twice, function(x) put(('  %s  %s'):format(tr('%d 回'):format(x.times), c('dim', loc(x)))) end)
  end
  options_view(true)
  autocmds_view()
  help_view(true)
  features_view()
  if res.messages ~= '' then
    local errs = vim.iter(vim.split(res.messages, '\n')):filter(function(l) return l:find('E%d+:') or l:find('^Error') end):totable()
    if #errs > 0 then
      section(tr('起動時のエラー'), #errs)
      limited(errs, function(l) put('  ' .. clip(l, 110)) end)
    end
  end
  put((tr('調べた割り当て %d・コマンド %d。先を追い切れなかった割り当て %d')):format(rep.counts.maps, rep.counts.commands, rep.counts.unknown))
elseif o.what == 'options' then
  options_view(false)
elseif o.what == 'autocmds' then
  if autocmds_view() == 0 then
    put(c('green', '✓ ') .. tr('問題は見つからなかった'))
  end
  put(tr('調べた autocmd %d (うち自分の設定 %d)'):format(res.autocmds.count, res.autocmds.mine))
elseif o.what == 'help' then
  help_view(false)
else
  features_view()
end

if vim.env.NEOVIM_DOCTOR_OUT then
  vim.fn.writefile(buf, vim.env.NEOVIM_DOCTOR_OUT)
end
io.stdout:write(table.concat(buf, '\n') .. '\n')
io.stdout:flush()
os.exit(failed and 1 or 0)
