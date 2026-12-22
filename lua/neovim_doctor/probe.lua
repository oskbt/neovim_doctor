--- 調べる対象の Neovim の中で、設定より先に読み込まれる。
--- 設定を読み終えたら調べて、結果をファイルに書いて終わる。
local root = vim.env.NEOVIM_DOCTOR_ROOT
local req = vim.mpack.decode(vim.fn.readblob(vim.env.NEOVIM_DOCTOR_REQ))
vim.env.NEOVIM_DOCTOR_ROOT, vim.env.NEOVIM_DOCTOR_REQ = nil, nil

local function load(name, ...)
  return assert(loadfile(root .. '/lua/neovim_doctor/' .. name .. '.lua'))(...)
end
local tr = load('i18n').tr(req.lang)
local H = load('history', tr)
local Help = load('help', H, tr)

local MODE_NAMES = { n = tr('ノーマル'), x = tr('ビジュアル'), s = tr('選択'), o = tr('オペレータ待ち'), i = tr('挿入'), c = tr('コマンドライン'), t = tr('端末') }

local function maps(mode)
  local out = {}
  local locals = {}
  for _, m in ipairs(H.buf_keymap(mode)) do
    locals[m.lhsraw] = m
    out[#out + 1] = m
  end
  for _, m in ipairs(H.keymap(mode)) do
    m.hidden_by = locals[m.lhsraw]
    out[#out + 1] = m
  end
  return out
end

--- 設定・プラグイン・Neovim 付属のどれか
local function owner(file)
  if not file or file == '' then
    return 'unknown'
  end
  if vim.startswith(file:lower(), H.norm(vim.env.VIMRUNTIME):lower()) then
    return 'nvim'
  end
  local mine = { [H.norm(vim.fn.stdpath('config'))] = true, [H.norm('~/.vim')] = true }
  if req.vimrc then
    mine[vim.fs.dirname(req.vimrc)] = true
  end
  for _, dir in ipairs(vim.api.nvim_list_runtime_paths()) do
    dir = H.norm(dir)
    if vim.startswith(file:lower(), dir:lower() .. '/') and not mine[dir] and not mine[dir:gsub('/after$', '')] then
      return 'plugin'
    end
  end
  return 'user'
end

--- 上書きの記録を、表示する形にする。
local function events(raw, mode)
  return vim.iter(H.of(raw, mode)):map(function(e)
    return { op = e.op, rhs = e.rhs, file = e.file, lnum = e.lnum, buffer = e.buffer, owner = owner(e.file) }
  end):totable()
end

--- `:help index` から、元からある機能を引く。
local function builtin(raw, mode)
  return Help.key(raw, mode)
end

--- 端末が区別して送れないことがあるキー
local function terminal_note(lhs)
  local notes = {}
  for key in lhs:gmatch('<[^<>]+>') do
    local mods, base = key:match('^<([CSMADcsmad%-]+)%-(.+)>$')
    mods = mods and mods:upper() or ''
    if mods:find('D') then
      notes[#notes + 1] = key .. tr(' (Cmd / Super) は多くの端末で届かない')
    elseif mods:find('C') and mods:find('S') and #base == 1 then
      notes[#notes + 1] = key .. tr(' は、端末によっては Shift なしと区別できない')
    elseif mods == 'C' and base:match('^[%d;,.=\'`%-+]$') then
      notes[#notes + 1] = key .. tr(' は、送れない端末がある')
    elseif (mods:find('C') or mods:find('S')) and base:lower():match('^cr$') or mods:find('S') and base:lower() == 'space' or mods:find('C') and base:lower() == 'bs' then
      notes[#notes + 1] = key .. tr(' は、端末によっては修飾キーなしと区別できない')
    elseif mods == 'C' and base:lower():match('^[im%[]$') then
      notes[#notes + 1] = key .. (tr(' は、端末によっては %s と同じ')):format(({ i = '<Tab>', m = '<CR>', ['['] = '<Esc>' })[base:lower()])
    end
  end
  return notes[1]
end

local function analyse_key(T, lhs, mode)
  local raw = H.raw(lhs)
  local r = { lhs = H.show(raw), mode = mode, mode_name = MODE_NAMES[mode], waits = {}, partial = {} }
  local all = maps(mode)
  for _, m in ipairs(all) do
    if m.lhsraw == raw then
      if m.hidden_by then
        r.hidden = T.map(m, mode)
      else
        r.current = T.map(m, mode)
        r.is_local = m.buffer ~= 0
        r.nowait = m.nowait == 1
      end
    elseif #m.lhsraw > #raw and vim.startswith(m.lhsraw, raw) then
      table.insert(r.waits, H.show(m.lhsraw))
    elseif #m.lhsraw < #raw and vim.startswith(raw, m.lhsraw) and m.nowait == 1 then
      table.insert(r.partial, H.show(m.lhsraw))
    end
  end
  r.events = events(raw, mode)
  r.builtin = builtin(raw, mode)
  local def = H.defaults[mode .. raw]
  if def then
    r.default = { rhs = def.rhs or def.desc or tr('Lua の関数'), desc = def.desc }
  end
  r.terminal = terminal_note(r.lhs)
  return r
end

local function strip(n)
  if n then
    n.nop, n.owner = n.nop, owner(n.file)
    n.worst = nil
    for _, c in ipairs(n.children) do
      strip(c)
    end
  end
  return n
end

local function key_report(T, lhs, modes)
  local out = {}
  for _, mode in ipairs(modes or H.MODES) do
    local r = analyse_key(T, lhs, mode)
    local used = r.current or r.hidden or #r.events > 0 or r.builtin or r.default
    if used or modes then
      strip(r.current)
      strip(r.hidden)
      out[#out + 1] = r
    end
  end
  return out
end

--- 全部のマップとコマンドを調べ、問題のあるものを返す。
local function full_report(T)
  local rep = { broken = {}, shadowed = {}, waits = {}, gone = {}, hidden = {}, commands = {}, counts = { maps = 0, commands = 0, unknown = 0 } }
  local by_id = {}
  for _, mode in ipairs(H.MODES) do
    local list = maps(mode)
    local raws = {}
    for _, m in ipairs(list) do
      raws[m.lhsraw] = true
    end
    table.sort(list, function(a, b) return a.lhsraw < b.lhsraw end)
    for i, m in ipairs(list) do
      if not m.lhs:match('^<Plug>') and not m.lhs:match('^<SNR>') then
        local node = T.map(m, mode)
        if not node.default then
          rep.counts.maps = rep.counts.maps + 1
          strip(node)
          local worst = T.worst(node)
          local id = m.lhsraw .. '\0' .. node.text .. '\0' .. tostring(node.lnum)
          if by_id[id] then
            table.insert(by_id[id].modes, mode)
          else
            local item = { lhs = H.show(m.lhsraw), modes = { mode }, node = node, worst = worst, owner = node.owner, culprit = T.culprit(node) }
            by_id[id] = item
            if worst == 'unknown' then
              rep.counts.unknown = rep.counts.unknown + 1
            end
            if worst == 'broken' or worst == 'warn' then
              table.insert(rep.broken, item)
            end
            -- 続きのあるマップがほかにあると、短いほうは待たされる
            if m.nowait ~= 1 and node.owner == 'user' then
              local longer = {}
              for j = i + 1, #list do
                if not vim.startswith(list[j].lhsraw, m.lhsraw) then
                  break
                end
                if #list[j].lhsraw > #m.lhsraw then
                  table.insert(longer, H.show(list[j].lhsraw))
                end
              end
              if #longer > 0 then
                table.insert(rep.waits, { lhs = H.show(m.lhsraw), mode = mode, longer = longer, file = node.file, lnum = node.lnum })
              end
            end
          end
          if m.hidden_by then
            table.insert(rep.hidden, { lhs = H.show(m.lhsraw), mode = mode, node = node, by = strip(T.map(m.hidden_by, mode)) })
          end
        end
      end
    end
    -- 上書き・消えた定義
    local done = {}
    for _, e in ipairs(H.events) do
      if e.modes[mode] and not done[e.raw] and not e.buffer then
        done[e.raw] = true
        local evs = vim.iter(events(e.raw, mode)):filter(function(x) return not x.buffer end):totable()
        local defs = vim.iter(evs):filter(function(x) return x.op == 'map' end):totable()
        local lhs = H.show(e.raw)
        local places, rhss = {}, {}
        for _, d in ipairs(defs) do
          places[d.file .. ':' .. d.lnum] = true
          rhss[d.rhs] = true
        end
        local internal = lhs:match('^<Plug>') or lhs:match('^<SNR>')
        if not internal and not raws[e.raw] and #defs > 0 then
          if vim.iter(defs):any(function(d) return d.owner == 'user' end) then
            table.insert(rep.gone, { lhs = lhs, mode = mode, events = evs })
          end
        elseif not internal and vim.tbl_count(places) > 1 and vim.tbl_count(rhss) > 1 and vim.iter(defs):any(function(d) return d.owner == 'user' end) then
          local cur = H.get(lhs, mode)
          local node = cur.lhs and strip(T.map(cur, mode)) or nil
          local key = lhs .. vim.inspect(places)
          if by_id[key] then
            table.insert(by_id[key].modes, mode)
          else
            by_id[key] = { lhs = lhs, modes = { mode }, events = defs, current = node }
            table.insert(rep.shadowed, by_id[key])
          end
        end
      end
    end
  end
  for name in vim.spairs(T.user_commands()) do
    rep.counts.commands = rep.counts.commands + 1
    local n = strip(T.cmd(name))
    local worst = T.worst(n)
    if worst == 'broken' or worst == 'warn' then
      table.insert(rep.commands, { node = n, worst = worst, owner = n.owner, culprit = T.culprit(n) })
    end
  end
  return rep
end

local function run_module(name, T)
  return load(name, H, tr, T, owner).check()
end

local function finish(res)
  local f = assert(io.open(req.out, 'wb'))
  f:write(vim.mpack.encode(res))
  f:close()
  -- 終了時の autocmd (セッションの保存など) は動かさない
  vim.o.eventignore = 'all'
  vim.cmd('qa!')
end

local function run()
  local res = {}
  local ok, err = xpcall(function()
    res.messages = vim.trim(vim.fn.execute('messages'))
    H.stop()
    local T = load('trace', H, tr)
    local v = vim.version()
    res.version = ('%d.%d.%d%s'):format(v.major, v.minor, v.patch, v.prerelease and '-dev' or '')
    res.vimrc = req.vimrc or vim.env.MYVIMRC and H.norm(vim.env.MYVIMRC) or ''
    res.home = H.norm('~')
    res.sources = #H.sources
    res.leader = vim.g.mapleader
    if req.what == 'key' then
      res.keys = key_report(T, req.arg, req.modes)
    elseif req.what == 'command' then
      res.node = strip(T.cmd((req.arg:gsub('^:', ''))))
    elseif req.what == 'function' then
      res.node = strip(T.func((req.arg:gsub('%(%)$', ''))))
    elseif req.what == 'all' then
      res.report = full_report(T)
      res.twice = vim.iter(H.times):filter(function(f, n) return n > 1 and owner(f) == 'user' end):map(function(f, n) return { file = f, times = n } end):totable()
    end
    if req.what == 'all' or req.what == 'options' then
      res.options = run_module('options', T)
    end
    if req.what == 'all' or req.what == 'autocmds' then
      res.autocmds = run_module('autocmds', T)
    end
    if req.what == 'all' or req.what == 'features' then
      res.features = load('features', H, tr, load)
    end
    if req.what == 'all' or req.what == 'help' then
      res.help = Help.check(T, req.arg, function(n) return strip(n) end, maps)
    end
  end, debug.traceback)
  if not ok then
    res.error = err
  end
  finish(res)
end

vim.cmd('silent! language messages C')
H.start(req.profile)
vim.api.nvim_create_autocmd('VimEnter', {
  once = true,
  callback = function()
    -- 画面が出てから動く遅延読み込みも済ませる
    vim.schedule(function()
      pcall(vim.api.nvim_exec_autocmds, 'UIEnter', {})
      vim.defer_fn(run, req.settle)
    end)
  end,
})
