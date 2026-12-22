--- 対象の Neovim に入っている :help を読み、載っている項目が使えるかを調べる。
local H, tr = ...
local M = {}

local SECTION = {
  ['*insert-index*'] = { 'i' }, ['*normal-index*'] = { 'n' }, ['*objects*'] = { 'x', 'o' }, ['*CTRL-W*'] = { 'n' },
  ['*g*'] = { 'n' }, ['*z*'] = { 'n' }, ['*operator-pending-index*'] = { 'o' }, ['*visual-index*'] = { 'x' },
  ['*ex-edit-index*'] = { 'c' }, ['*terminal-mode-index*'] = { 't' },
}

---@class tuner.Doc
---@field name string
---@field desc string
---@field raw? string
---@field mode? string

local keys, commands ---@type tuner.Doc[], tuner.Doc[]

--- `CTRL-W CTRL-V` のような書き方を lhs に直す。
local function to_lhs(key)
  key = key:gsub('^%["x%]', ''):gsub('{count}', ''):gsub('^{"?.-}', ''):gsub('%s*[{%[]%a.*$', '')
  key = key:gsub('CTRL%-SHIFT%-(%S)', '<C-S-%1>'):gsub('CTRL%-(%b<>)', function(k)
    return '<C-' .. k:sub(2)
  end)
  key = key:gsub('CTRL%-(%S)', '<C-%1>'):gsub(' ', '')
  return key
end

local function read_index()
  if keys then
    return
  end
  keys, commands = {}, {}
  local ok, l = pcall(vim.fn.readfile, vim.env.VIMRUNTIME .. '/doc/index.txt')
  local modes, ex
  for _, line in ipairs(ok and l or {}) do
    if line:match('^%d[%d.]*%s') then
      modes, ex = nil, line:find('*ex-cmd-index*', 1, true) ~= nil
      for tag, m in pairs(SECTION) do
        if line:find(tag, 1, true) then
          modes = m
        end
      end
      if line:match('^2%.3') then
        modes = { 'n' }
      end
    end
    local tag, rest = line:match('^|([^|]+)|%s+(.+)$')
    if tag == nil then
      tag, rest = line:match('^|(%S+)|%s+(.+)$') -- |CTRL-W_bar| の行など
    end
    if rest and ex then
      local name = rest:match('^:(%S+)')
      if name then
        commands[#commands + 1] = { name = ':' .. name, desc = vim.trim(rest:match('^%S+%s+(.*)$') or ''), cmd = (name:gsub('[%[%]]', '')) }
      end
    elseif rest and modes then
      local key, desc = rest:match('^(.-)\t+(.*)$')
      if key and not desc:match('^not used') then
        desc = vim.trim((desc:gsub('^%d[,%d]*%s+', '')))
        for _, mode in ipairs(modes) do
          keys[#keys + 1] = { name = vim.trim(key), desc = desc, raw = H.raw(to_lhs(vim.trim(key))), mode = mode }
        end
      end
    end
  end
end

function M.key(raw, mode)
  read_index()
  for _, k in ipairs(keys) do
    if k.raw == raw and k.mode == mode and raw ~= '' then
      return { key = k.name, desc = k.desc }
    end
  end
end

local SKIP = {}
for w in ('strchr strrchr strstr strcasestr strpbrk strspn strcspn FileExplorer UserGettingBored vim.fs.copy vim.fs.exists vim.fs.read vim.fs.write'):gmatch('%S+') do
  SKIP[w] = true
end

--- `:help` の tags から、名前と載っているファイルを得る。
local function tags()
  local out = {}
  for _, line in ipairs(vim.fn.readfile(vim.env.VIMRUNTIME .. '/doc/tags')) do
    local tag, file = line:match('^([^\t]+)\t([^\t]+)')
    if tag and file ~= 'deprecated.txt' and file ~= 'vim_diff.txt' then
      out[#out + 1] = { tag = tag, file = file }
    end
  end
  return out
end

local function resolve(path)
  local v = _G
  if path:match('^vim%.opt:') then
    path = 'vim.opt.path.' .. path:match(':(.+)')
  end
  for part in path:gmatch('[^.:]+') do
    local ok, next_v = pcall(function()
      return v[part]
    end)
    if not ok or next_v == nil then
      return false
    end
    v = next_v
  end
  return true
end

--- @param what? string 種類。なければ全部
--- @param strip fun(n:table):table
--- @param maps fun(mode:string):table[]
function M.check(T, what, strip, maps)
  read_index()
  local out = {}
  local function want(kind)
    if what and what ~= kind then
      return false
    end
    out[kind] = {}
    return true
  end

  if want('keys') then
    local by_mode = {}
    for _, k in ipairs(keys) do
      if not by_mode[k.mode] then
        by_mode[k.mode] = {}
        for _, m in ipairs(maps(k.mode)) do
          if not m.hidden_by then
            by_mode[k.mode][m.lhsraw] = m
          end
        end
      end
      local x = { name = k.name, desc = k.desc, mode = k.mode, state = 'ok' }
      local m = k.raw ~= '' and by_mode[k.mode][k.raw]
      if m then
        local n = strip(T.map(m, k.mode))
        if not n.default then
          local w = T.worst(n)
          x.state = w == 'broken' and 'broken' or 'replaced'
          x.note, x.file, x.lnum = n.text, n.file, n.lnum
        end
      else
        -- 前半のキーだけの割り当てがあると、そこで止まる
        for i = 1, #k.raw - 1 do
          local p = by_mode[k.mode][k.raw:sub(1, i)]
          if p then
            local n = strip(T.map(p, k.mode))
            -- nnoremap c "_c のように、同じキーで終わるなら続きも効く
            local passes = p.noremap == 1 and p.expr ~= 1 and p.rhs and vim.endswith(H.raw(p.rhs), p.lhsraw)
            if not n.default and not passes then
              x.state, x.note, x.file, x.lnum = 'blocked', (tr('先に %s が動く')):format(n.text), n.file, n.lnum
              break
            end
          end
        end
      end
      table.insert(out.keys, x)
    end
  end

  if want('commands') then
    local abbr = {}
    for _, a in ipairs(vim.fn.maplist(true)) do
      if a.mode:find('[c!]') then
        abbr[a.lhs] = a
      end
    end
    for _, c in ipairs(commands) do
      local x = { name = c.name, desc = c.desc, state = 'ok' }
      if c.cmd:match('^%a+$') and vim.fn.exists(':' .. c.cmd) == 0 then
        x.state = 'missing'
      elseif c.cmd:match('^%a+$') then
        -- 名前を打つと別のものに変わる省略形
        local short = c.name:match('^:([^%[]+)')
        local a = abbr[c.cmd] or abbr[short]
        if a then
          x.state, x.note = 'replaced', (tr('省略形で変わる: %s → %s')):format(a.lhs, a.rhs or tr('Lua の関数'))
          x.file, x.lnum = H.script(a.sid), a.lnum
        end
      end
      table.insert(out.commands, x)
    end
  end

  local rpc ---@type table<string,true>? 外からしか呼べない関数もある
  local simple = {
    functions = { '^([%l][%w_]*)%(%)$', { ['vimfn.txt'] = true, ['builtin.txt'] = true, ['testing.txt'] = true }, function(n) return vim.fn.exists('*' .. n) == 1 end },
    options = { "^'(%l%l+)'$", { ['options.txt'] = true }, function(n) return vim.fn.exists('+' .. n) == 1 end },
    events = { '^(%u%a+)$', { ['autocmd.txt'] = true }, function(n) return vim.fn.exists('##' .. n) == 1 end },
    lua = { '^(vim%.[%w_.:]+)%(%)$', nil, resolve },
    api = { '^(nvim_[%w_]+)%(%)$', { ['api.txt'] = true }, function(n)
      rpc = rpc or vim.iter(vim.fn.api_info().functions):fold({}, function(acc, f)
        acc[f.name] = true
        return acc
      end)
      return vim.api[n] ~= nil or rpc[n] or n == 'nvim__exec_lua_fast'
    end },
  }
  local list
  for kind, d in pairs(simple) do
    if want(kind) then
      list = list or tags()
      for _, t in ipairs(list) do
        local name = t.tag:match(d[1]) or ''
        -- no… は切り替えの書き方、SKIP は別名や例として載っているだけのもの
        local skip = SKIP[name] or kind == 'options' and name:match('^no') and vim.fn.exists('+' .. name:sub(3)) == 1
        if name ~= '' and not skip and (not d[2] or d[2][t.file]) then
          table.insert(out[kind], { name = name, state = d[3](name) and 'ok' or 'missing', desc = nil })
        end
      end
    end
  end
  return out
end

return M
