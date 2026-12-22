--- 設定の読み込み中に、マップがどこで何回定義されたかを記録する。
---
--- Neovim は最後の定義しか覚えていないので、次の 3 つを合わせる。
---   1. Lua の API を包んで、呼ばれた場所を記録する
---   2. `:profile` で「実際に実行された行」を調べ、その中の map 文を読む
---   3. ファイルを 1 つ読むごとに map の一覧を比べる (execute で組み立てたマップ用)
local tr = ...
local M = {}

M.MODES = { 'n', 'x', 's', 'o', 'i', 'c', 't' }

---@class tuner.Event
---@field op 'map'|'unmap'
---@field raw string lhs の内部表現
---@field modes table<string,true>
---@field rhs string
---@field file string
---@field lnum integer
---@field buffer boolean
---@field order number

M.events = {} ---@type tuner.Event[]
M.sources = {} ---@type string[]
M.option_events = {} ---@type {name:string, op:string, text:string, scoped:boolean, gone:boolean, file:string, lnum:integer}[]
M.times = {} ---@type table<string,integer> 読み込まれた回数
M.commands = {} ---@type table<string,{file:string,lnum:integer}>
local TOOL = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')):lower()
local order_of = {} ---@type table<string,integer>
local seen = {} ---@type table<string,true>

local function norm(p)
  return vim.fs.normalize(vim.fn.fnamemodify(p, ':p'))
end
M.norm = norm

--- 表示用の書き方。字形のない文字は番号で出す。
function M.show(raw)
  return (vim.fn.keytrans(raw):gsub('[\238\239][\128-\191][\128-\191]', function(ch)
    local n = vim.fn.char2nr(ch)
    return n >= 0xE000 and n <= 0xF8FF and ('<Char-0x%X>'):format(n) or ch
  end))
end

function M.raw(lhs)
  lhs = lhs:gsub('<[Ss][Ii][Dd]>', '<SNR>') -- 読み込み中でないと置き換えられない
  return vim.api.nvim_replace_termcodes(lhs, true, true, true)
end

--- map 系コマンドの名前から、効くモードを得る。
---@param mode string '', 'n', 'v', '!' など (maparg() や keymap.set の mode も同じ)
function M.modeset(mode)
  local set = {}
  if mode == '' or mode == ' ' then
    mode = 'nvo'
  end
  for c in mode:gmatch('.') do
    if c == 'v' then
      set.x, set.s = true, true
    elseif c == '!' then
      set.i, set.c = true, true
    elseif c == 'l' then
      set.i, set.c = true, true
    else
      set[c] = true
    end
  end
  return set
end

local function add(ev)
  ev.order = (order_of[ev.file] or #M.sources + 1) * 1e6 + ev.lnum
  local key = table.concat({ ev.op, ev.raw, ev.file, ev.lnum, tostring(ev.buffer) }, '\0')
  if seen[key] then
    for m in pairs(ev.modes) do
      seen[key].modes[m] = true
    end
    return
  end
  seen[key] = ev
  table.insert(M.events, ev)
end

local texts = {} ---@type table<string,string[]>
--- `lnum` 行が `lua << EOF` の中なら、その始まりの行。
function M.heredoc(file, lnum)
  if not texts[file] then
    local ok, l = pcall(vim.fn.readfile, file)
    texts[file] = ok and l or {}
  end
  local l = texts[file]
  for i = lnum, 1, -1 do
    local marker = (l[i] or ''):match('^%s*:?lua%s*<<%s*(.-)%s*$')
    if marker then
      marker = marker:gsub('^trim%s*', '')
      marker = marker == '' and '.' or marker
      -- 終わりの行までに入っているか
      for j = i + 1, lnum - 1 do
        if vim.trim(l[j]) == marker then
          return
        end
      end
      return i
    end
  end
end

--- 呼び出し元 (Neovim 自身のファイルは飛ばす)
local function caller()
  local inner = 0 -- Vim script の中の Lua での行
  for level = 3, 30 do
    local info = debug.getinfo(level, 'Sl')
    if not info then
      break
    end
    if info.source == ':lua' then
      inner = info.currentline
    end
    local file = info.source:match('^@(.+)')
    if file and not file:find('^vim/') then
      file = norm(file)
      if not file:find('/lua/vim/', 1, true) and not vim.startswith(file:lower(), TOOL) then
        return file, info.currentline
      end
    end
  end
  -- Vim script の中の :lua など
  local sfile, line = vim.fn.expand('<script>'), vim.fn.expand('<slnum>')
  if sfile ~= '' and not sfile:find('^<') then
    sfile, line = norm(sfile), tonumber(line) or 0
    local first = inner > 0 and M.heredoc(sfile, line)
    return sfile, first and first + inner or line
  end
  return '', 0
end

local function wrap_api()
  local api = vim.api
  local function hook(name, fn)
    local orig = api[name]
    api[name] = function(...)
      pcall(fn, ...)
      return orig(...)
    end
  end
  local function set(buffer, mode, lhs, rhs, opts)
    local file, lnum = caller()
    if opts and opts.callback then
      rhs = tr('<Lua の関数>')
    end
    add({ op = 'map', raw = M.raw(lhs), modes = M.modeset(mode), rhs = rhs, file = file, lnum = lnum, buffer = buffer })
  end
  local function del(buffer, mode, lhs)
    local file, lnum = caller()
    add({ op = 'unmap', raw = M.raw(lhs), modes = M.modeset(mode), rhs = '', file = file, lnum = lnum, buffer = buffer })
  end
  hook('nvim_set_keymap', function(m, l, r, o) set(false, m, l, r, o) end)
  hook('nvim_buf_set_keymap', function(_, m, l, r, o) set(true, m, l, r, o) end)
  hook('nvim_del_keymap', function(m, l) del(false, m, l) end)
  hook('nvim_buf_del_keymap', function(_, m, l) del(true, m, l) end)
  local function command(name)
    local file, lnum = caller()
    if file ~= '' then
      M.commands[name] = { file = file, lnum = lnum }
    end
  end
  hook('nvim_set_option_value', function(name, value, o)
    local file, lnum = caller()
    if file ~= '' then
      add_option(name, '=', name .. '=' .. tostring(value), o and (o.scope == 'local' or o.buf or o.win) and true or false, file, lnum)
    end
  end)
  hook('nvim_create_user_command', command)
  hook('nvim_buf_create_user_command', function(_, name) command(name) end)
end

--- lhsraw を M.raw() と同じ形に揃える。CTRL などを含むキーには 2 通りの表現がある。
local function canon(m)
  if m.lhsraw then
    m.lhsraw = m.lhsrawalt or m.lhsraw
  end
  return m
end

function M.keymap(mode)
  return vim.tbl_map(canon, vim.api.nvim_get_keymap(mode))
end

function M.buf_keymap(mode)
  return vim.tbl_map(canon, vim.api.nvim_buf_get_keymap(0, mode))
end

function M.get(lhs, mode)
  return canon(vim.fn.maparg(lhs, mode, false, true))
end

--- オプションの正式な名前。この Neovim で何も起きないものは gone。
local function option_name(name)
  local ok, i = pcall(vim.api.nvim_get_option_info2, name, {})
  if ok then
    return i.name, vim.fn.exists('+' .. name) == 0
  end
  return name, vim.fn.exists('+' .. name) == 0
end

local function add_option(name, op, text, scoped, file, lnum)
  local real, gone = option_name(name)
  table.insert(M.option_events, { name = real, op = op, text = text, value = vim.startswith(text, name) and real .. text:sub(#name + 1) or text, scoped = scoped, gone = gone, file = file, lnum = lnum })
end

--- `:set` や `let &x =` の文から、設定したオプションを記録する。
local function read_set(stmt, file, lnum)
  local s = vim.trim(stmt):gsub('^:+%s*', ''):gsub('^sil%a*!?%s+', '')
  local let, op = s:match('^let%s+&(%a[%w:]*)%s*([.+%-]?)=')
  if let then
    local scope, name = let:match('^([lg]):(.+)$')
    add_option(name or let, op == '' and '=' or '+=', s, scope == 'l', file, lnum)
    return
  end
  local cmd, rest = s:match('^(set?l?o?c?a?l?)%s+(.+)$')
  if not cmd or not (cmd == 'se' or cmd == 'set' or cmd:match('^setl')) then
    cmd, rest = s:match('^(setg%a*)%s+(.+)$')
    if not cmd then
      return
    end
  end
  for item in rest:gsub('\\ ', '\1'):gmatch('%S+') do
    if item:sub(1, 1) == '"' then
      break
    end
    item = item:gsub('\1', '\\ ')
    local name, o = item:match('^(%a+)([+^%-]?=)')
    if not name then
      name, o = item:match('^(%a+):')
      o = name and '='
    end
    if not name and item:match('^%a+[!&]?%a*$') then
      name = item:match('^%a+')
      if vim.fn.exists('&' .. name) == 0 then
        name = vim.startswith(name, 'inv') and name:sub(4) or name:gsub('^no', '')
      end
      o = '='
    end
    if name then
      add_option(name, o, item, cmd:match('^setl') ~= nil, file, lnum)
    end
  end
end

local names = {} ---@type table<string,{op:string,mode:string}>
do
  -- {名前, 省略できる最短の長さ, モード}
  local function def(op, full, min, mode)
    for i = min, #full do
      names[full:sub(1, i)] = { op = op, mode = mode }
    end
  end
  for _, p in ipairs({ { 'n', 2, 5 }, { 'v', 2, 4 }, { 'x', 2, 4 }, { 's', 4, 4 }, { 'o', 2, 4 }, { 'i', 2, 4 }, { 'c', 2, 4 }, { 't', 3, 4 }, { 'l', 2, 4 } }) do
    local c = p[1]
    def('map', c .. 'map', p[2], c)
    def('map', c .. 'noremap', c == 'n' and 2 or (c == 't' and 3 or c == 's' and 4 or 3), c)
    def('unmap', c .. 'unmap', c == 's' and 4 or (c == 't' and 5 or c == 'l' and 2 or 3), c)
  end
  names.nn, names.no, names.nm = { op = 'map', mode = 'n' }, nil, { op = 'map', mode = 'n' }
  def('map', 'map', 3, '')
  def('map', 'noremap', 2, '')
  def('unmap', 'unmap', 3, '')
end

--- Vim script の 1 文が map 文なら読み取る。
---@return {op:string,mode:string,lhs:string,rhs:string,buffer:boolean}?
function M.parse_map(stmt)
  local s = stmt:gsub('^[%s:]+', '')
  while true do
    local rest = s:match('^sil%a*!?%s+(.*)') or s:match('^keepp%a*%s+(.*)')
    if not rest then
      break
    end
    s = rest:gsub('^[%s:]+', '')
  end
  local name, bang, rest = s:match('^(%a+)(!?)%s+(.*)$')
  local def = name and names[name]
  if not def then
    return
  end
  local mode = bang == '!' and '!' or def.mode
  local buffer, unique = false, false
  while true do
    local flag, tail = rest:match('^<(%a+)>%s*(.*)$')
    local f = flag and flag:lower()
    if f == 'buffer' then
      buffer = true
    elseif f == 'unique' then
      unique = true
    elseif not (f == 'silent' or f == 'expr' or f == 'nowait' or f == 'script' or f == 'special') then
      break
    end
    rest = tail
  end
  local lhs, rhs = rest:match('^(%S+)%s*(.-)%s*$')
  if not lhs or (def.op == 'map' and rhs == '') then
    return -- 引数なしは一覧表示
  end
  lhs, rhs = lhs:gsub('\\|', '|'), rhs:gsub('\\|', '|')
  return { op = def.op, mode = mode, lhs = lhs, rhs = rhs, buffer = buffer, unique = unique }
end

--- 行を `|` で文に分ける。
local function statements(line)
  local out, cur, i = {}, '', 1
  while i <= #line do
    local c = line:sub(i, i)
    if c == '\\' or c == '\22' then
      cur, i = cur .. line:sub(i, i + 1), i + 1
    elseif c == '|' then
      out[#out + 1], cur = cur, ''
    else
      cur = cur .. c
    end
    i = i + 1
  end
  out[#out + 1] = cur
  return out
end

local function read_profile(path)
  local file, lnum ---@type string?, integer
  for line in io.lines(path) do
    line = line:gsub('\r$', '')
    local script = line:match('^SCRIPT  (.+)$')
    if script then
      file, lnum = norm(script), -1
    elseif file and lnum < 0 and line:match('^Sourced %d+ time') then
      M.times[file] = tonumber(line:match('%d+'))
    elseif line:match('^FUNCTION ') then
      file = nil
    elseif file then
      if lnum < 0 then
        if line:match('^count  total') then
          lnum = 0
        end
      else
        lnum = lnum + 1
        local text = line:sub(29)
        if tonumber(line:sub(1, 5)) and (text:find('se[t ]') or text:find('let &', 1, true)) and not text:match('^%s*au%a*!?%s') then
          for _, st in ipairs(statements(text)) do
            pcall(read_set, st, file, lnum)
          end
        end
        if tonumber(line:sub(1, 5)) and text:lower():find('map', 1, true) or text:match('^%s*[nvxoic]no?r?%a*%s') then
          if not text:match('^%s*au%a*!?%s') then
            for _, st in ipairs(statements(text)) do
              local m = tonumber(line:sub(1, 5)) and M.parse_map(st)
              if m then
                add({ op = m.op, raw = M.raw(m.lhs), modes = M.modeset(m.mode), rhs = m.rhs, file = file, lnum = lnum, buffer = m.buffer, unique = m.unique })
              end
            end
          end
        end
      end
    end
  end
end

local script_names = {}
function M.script(sid)
  if not sid or sid <= 0 then
    return nil
  end
  if script_names[sid] == nil then
    local info = vim.fn.getscriptinfo({ sid = sid })[1]
    script_names[sid] = info and norm(info.name) or false
  end
  return script_names[sid] or nil
end

local last = {} ---@type table<string,string>
local function snapshot()
  local script = M.script
  for _, mode in ipairs(M.MODES) do
    for _, m in ipairs(M.keymap(mode)) do
      local key, val = mode .. m.lhsraw, m.sid .. ':' .. m.lnum
      if last[key] ~= val then
        last[key] = val
        local file = script(m.sid)
        if file and m.lnum > 0 then
          add({ op = 'map', raw = m.lhsraw, modes = { [mode] = true }, rhs = m.rhs or tr('<Lua の関数>'), file = file, lnum = m.lnum, buffer = false })
        end
      end
    end
  end
end

local prof ---@type string
--- Neovim が最初から持っているマップ
M.defaults = {} ---@type table<string, table>

function M.start(profile_path)
  prof = profile_path
  for _, mode in ipairs(M.MODES) do
    for _, m in ipairs(M.keymap(mode)) do
      M.defaults[mode .. m.lhsraw] = m
      last[mode .. m.lhsraw] = m.sid .. ':' .. m.lnum
    end
  end
  wrap_api()
  vim.cmd('profile start ' .. vim.fn.fnameescape(prof))
  vim.cmd('profile! file *')
  local group = vim.api.nvim_create_augroup('neovim_doctor', {})
  vim.api.nvim_create_autocmd('SourcePre', {
    group = group,
    callback = function(a)
      local file = norm(a.file)
      if not order_of[file] then
        table.insert(M.sources, file)
        order_of[file] = #M.sources
      end
    end,
  })
  vim.api.nvim_create_autocmd('SourcePost', { group = group, callback = function() pcall(snapshot) end })
end

function M.stop()
  pcall(vim.api.nvim_del_augroup_by_name, 'neovim_doctor')
  snapshot()
  vim.cmd('profile dump')
  read_profile(prof)
  vim.fn.delete(prof)
  table.sort(M.events, function(a, b)
    return a.order < b.order
  end)
  for i, e in ipairs(M.option_events) do
    e.order = (order_of[e.file] or 1e6) * 1e6 + e.lnum + i * 1e-6
  end
  table.sort(M.option_events, function(a, b)
    return a.order < b.order
  end)
end

local sids ---@type table<string,integer>?
--- 読み込み済みのスクリプトの番号
function M.sid(file)
  if not sids then
    sids = {}
    for _, s in ipairs(vim.fn.getscriptinfo()) do
      sids[M.norm(s.name):lower()] = s.sid
    end
  end
  return sids[file:lower()]
end

--- `raw` を `mode` で定義・削除した記録。今効いているものを最後に置く。
function M.of(raw, mode)
  local cur = M.get(vim.fn.keytrans(raw), mode)
  local file = cur.lhs and M.script(cur.sid)
  local out, win = {}, nil
  for _, e in ipairs(M.events) do
    if e.raw == raw and e.modes[mode] then
      if file and e.op == 'map' and e.file == file and e.lnum == cur.lnum then
        win = e
      elseif not e.unique then -- <unique> は、先にあれば定義されない
        out[#out + 1] = e
      end
    end
  end
  out[#out + 1] = win
  return out
end

return M
