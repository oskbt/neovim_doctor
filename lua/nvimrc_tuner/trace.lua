--- マップ・コマンド・関数を、実行せずに最後までたどる。
local H, tr = ...
local M = {}

---@class tuner.Node
---@field kind string map / command / function / lua / 外部 …
---@field text string
---@field file? string
---@field lnum? integer
---@field status 'ok'|'warn'|'broken'|'unknown'
---@field note? string
---@field children tuner.Node[]

local RANK = { ok = 0, unknown = 1, warn = 2, broken = 3 }
local MAX_DEPTH = 7

local function node(kind, text, status, note)
  return { kind = kind, text = text, status = status or 'ok', note = note, children = {} }
end

---@return tuner.Node
local function push(parent, child)
  table.insert(parent.children, child)
  return child
end

--- 自分と子のうち、いちばん悪い状態
function M.worst(n)
  local w = n.status
  for _, c in ipairs(n.children) do
    local s = M.worst(c)
    if RANK[s] > RANK[w] then
      w = s
    end
  end
  return w
end

--- 問題のある末端
function M.culprit(n)
  local w = M.worst(n)
  if n.status == w then
    return n
  end
  for _, c in ipairs(n.children) do
    if M.worst(c) == w then
      return M.culprit(c)
    end
  end
  return n
end

local files = {} ---@type table<string,string[]|false>
local function lines_of(path)
  if files[path] == nil then
    local ok, l = pcall(vim.fn.readfile, path)
    files[path] = ok and l or false
  end
  return files[path] or nil
end

--------------------------------------------------------------------------------
-- まだ読み込まれていないプラグイン

local lazy_dirs ---@type {name:string,dir:string}[]?
local function lazies()
  if lazy_dirs then
    return lazy_dirs
  end
  lazy_dirs = {}
  local loaded = {}
  for _, dir in ipairs(vim.api.nvim_list_runtime_paths()) do
    loaded[H.norm(dir):lower()] = true
  end
  local function put(name, dir)
    if dir and dir ~= '' and not loaded[H.norm(dir):lower()] then
      table.insert(lazy_dirs, { name = name, dir = H.norm(dir) })
    end
  end
  pcall(function()
    if vim.fn.exists('*dein#get') == 1 then
      for name, p in pairs(vim.fn['dein#get']()) do
        if p.sourced ~= 1 and p.sourced ~= true then
          put(name, p.rtp ~= '' and p.rtp or p.path)
        end
      end
    end
  end)
  pcall(function()
    if package.loaded['lazy.core.config'] then
      for name, p in pairs(require('lazy.core.config').plugins) do
        if not (p._ and p._.loaded) then
          put(name, p.dir)
        end
      end
    end
  end)
  pcall(function()
    for name, p in pairs(vim.g.plugs or {}) do
      put(name, p.dir)
    end
  end)
  for _, dir in ipairs(vim.fn.globpath(vim.o.packpath, 'pack/*/opt/*', true, true)) do
    put(vim.fs.basename(dir), dir)
  end
  return lazy_dirs
end

--- runtimepath から探し、なければ未読み込みのプラグインから探す。
---@return string? file, string? plugin 未読み込みのときの名前
local function find_runtime(rels)
  for _, rel in ipairs(rels) do
    local f = vim.api.nvim_get_runtime_file(rel, false)[1]
    if f then
      return H.norm(f)
    end
  end
  for _, p in ipairs(lazies()) do
    for _, rel in ipairs(rels) do
      if vim.uv.fs_stat(p.dir .. '/' .. rel) then
        return p.dir .. '/' .. rel, p.name
      end
    end
  end
end

--------------------------------------------------------------------------------
-- 式

local function escape(s)
  return (s:gsub('%p', '%%%0'))
end

local PROGRAM_CALLS = { system = true, systemlist = true, termopen = true, jobstart = true, job_start = true, term_start = true }

local shell_builtin = {}
for w in ('dir copy del move echo type start cd set if for call mkdir rmdir ren cls exit export test source . exec [ { ('):gmatch('%S+') do
  shell_builtin[w] = true
end

---@param parent tuner.Node
---@param cmdline string
---@param sure boolean 必ず通る場所か
local function trace_program(parent, cmdline, sure)
  local prog = cmdline:match('^%s*"([^"]+)"') or cmdline:match('^%s*([^%s|&;<>]+)')
  if not prog or prog:find('[$%%`#*?{}~]') or shell_builtin[prog:lower()] or prog == '' then
    return
  end
  if vim.fn.executable(prog) == 1 then
    push(parent, node(tr('外部'), prog))
  else
    push(parent, node(tr('外部'), prog, sure and 'broken' or 'warn', tr('PATH に見つからない')))
  end
end

local trace_function, trace_ex, trace_lua, static ---@type function, function, function, function

--- 文字列を空にした式と、`f('…')` の形の呼び出しの最初の文字列を返す。
local function strip_strings(s)
  local out, firsts, i = {}, {}, 1
  while i <= #s do
    local c = s:sub(i, i)
    if c == "'" or c == '"' then
      local j, buf = i + 1, {}
      while j <= #s do
        local d = s:sub(j, j)
        if c == '"' and d == '\\' then
          buf[#buf + 1], j = s:sub(j, j + 1), j + 1
        elseif d == c then
          if c == "'" and s:sub(j + 1, j + 1) == "'" then
            buf[#buf + 1], j = "'", j + 1
          else
            break
          end
        else
          buf[#buf + 1] = d
        end
        j = j + 1
      end
      if j > #s and c == '"' then
        break -- コメント
      end
      local callee = table.concat(out):match('([%w_#:<>.]+)%(%s*%[?%s*$')
      if callee then
        firsts[callee] = firsts[callee] or table.concat(buf)
      end
      out[#out + 1] = "''"
      i = j
    else
      out[#out + 1] = c
    end
    i = i + 1
  end
  return table.concat(out), firsts
end

local function sid_name(name, sid)
  local short = name:match('^s:(.*)') or name:match('^<SID>(.*)')
  return short and sid and '<SNR>' .. sid .. '_' .. short or name
end

---@param ctx {sid?:integer, file?:string, depth:integer, seen:table, sure:boolean}
local function trace_expr(parent, expr, ctx)
  local bare, firsts = strip_strings(expr)
  local done = {}
  for pre, name in ('\n' .. bare):gmatch('([^%w_#:<>.&$])([%a_<][%w_#:<>.]*)%(') do
    -- exists('*f') で確かめてから呼んでいるものは、なくても困らない
    local guarded = expr:find('exists%([\'"]%*' .. escape(name) .. '[\'"]%)') and vim.fn.exists('*' .. name) == 0
    if not done[name] and pre ~= '{' and not guarded then
      done[name] = true
      if name:match('%.') and not name:match('^v:lua%.') then
        -- 辞書に入った関数は、実行するまで中身が分からない
      elseif name:match('^v:lua%.') then
        push(parent, node('lua', name .. '()', 'unknown', tr('v:lua の先は追わない')))
      elseif name:match('^[%l_][%w_]*$') then
        -- 組み込み関数
        if vim.fn.exists('*' .. name) == 0 then
          push(parent, node('function', name .. '()', ctx.sure and 'broken' or 'warn', tr('この Neovim にない組み込み関数')))
        elseif PROGRAM_CALLS[name] and firsts[name] then
          trace_program(parent, firsts[name], ctx.sure)
        end
      elseif name:match('^%u') or name:find('#') or name:match('^s:') or name:match('^g:%u') or name:match('^<S') then
        local real = sid_name(name, ctx.sid):gsub('^g:', '')
        if name:match('^g:') and not real:find('#') and vim.fn.exists('g:' .. real) == 1 then
          push(parent, node('function', name .. '()', 'unknown', tr('変数に入った関数')))
        else
          trace_function(parent, real, ctx)
        end
      end
    end
  end
end

--------------------------------------------------------------------------------
-- 関数

--- `verbose` の出力から定義場所を読む。
local function last_set(cmd)
  local ok, out = pcall(vim.fn.execute, 'verbose ' .. cmd, 'silent!')
  if not ok then
    return
  end
  local file, lnum = out:match('Last set from (.-) line (%d+)')
  if file and not file:match('^Lua') then
    return H.norm(vim.fn.expand(file)), tonumber(lnum)
  end
end

--- has() や exists() だけの条件なら、値を求める。
---@return boolean? 分からなければ nil
function static(cond, ctx)
  cond = vim.trim(cond:gsub('%s+"[^"]*$', ''))
  local vars = ctx.sid and (vim.fn.getscriptinfo({ sid = ctx.sid })[1] or {}).variables or {}
  local unknown = false
  local function number(v)
    v = v == true and 1 or v == false and 0 or v
    if type(v) ~= 'number' then
      unknown = true
      return '0'
    end
    return ' ' .. v .. ' '
  end
  local function eval(x)
    local ok, v = pcall(vim.api.nvim_eval, x)
    return ok and v or nil
  end
  local e = cond:gsub('exists%([\'"][^\'"]*[\'"]%)', function(x)
    if x:find('[bwtlasg]:') or x:find('%([\'"][%w_]') then -- 関数の中でしか分からない変数
      unknown = true
    end
    return number(eval(x))
  end):gsub('has%([\'"][^\'"]*[\'"]%)', function(x)
    return number(eval(x))
  end):gsub('executable%([\'"][^\'"]*[\'"]%)', function(x)
    return number(eval(x))
  end):gsub('s:([%w_]+)', function(x)
    -- 途中で変わらない変数だけ
    local sets = 0
    for _, l in ipairs(ctx.file and lines_of(ctx.file) or {}) do
      if l:match('%f[%a]let%s+s:' .. x .. '%s*[.+%-]?=') then
        sets = sets + 1
      end
    end
    return number(sets == 1 and vars[x] or nil)
  end)
  if unknown or not e:match('^[%d%s!&|()]+$') then
    return nil
  end
  local ok, v = pcall(vim.api.nvim_eval, e)
  if ok then
    return v ~= 0
  end
end

--- 関数の中身を文ごとにたどる。
local function trace_body(n, file, lnum, ctx)
  local l = lines_of(file)
  if not l then
    return
  end
  local stmts = {}
  local marker ---@type string? ヒアドキュメントの終わり
  for i = lnum + 1, #l do
    local s = l[i]
    if marker then
      if vim.trim(s) == marker then
        marker = nil
      end
      goto next_line
    end
    marker = s:match('^%s*%a[%w]*%s*<<%s*(%S+)%s*$') or s:match('^%s*let%s+.-=<<.-(%S+)%s*$')
    if marker == 'trim' then
      marker = '.'
    end
    if marker then
      goto next_line
    end
    if s:match('^%s*endf') then
      break
    end
    local cont = s:match('^%s*\\(.*)')
    if cont and #stmts > 0 then
      stmts[#stmts].s = stmts[#stmts].s .. cont
    elseif not s:match('^%s*"') and s:match('%S') then
      stmts[#stmts + 1] = { s = s, l = i }
    end
    ::next_line::
  end
  -- if などの入れ子。live: true=必ず通る false=通らない nil=分からない
  local stack, returned = {}, false
  local function state()
    local all = true
    for _, b in ipairs(stack) do
      if b.live == false then
        return false
      end
      all = all and b.live == true
    end
    return all
  end
  local function visit(s, sure)
    s = vim.trim(s):gsub('^:+%s*', '')
    local head, test, yes, no = s:match('^(.-)(!?has%([\'"][^\'"]+[\'"]%))%s*%?(.*)%s:%s(.*)$')
    if test and static(test, ctx) ~= nil then
      s = head .. (static(test, ctx) and yes or no)
    end
    local word = s:match('^(%a+)') or ''
    local sub = { sid = ctx.sid, file = ctx.file, depth = ctx.depth + 1, seen = ctx.seen, loose = ctx.loose,
      sure = sure and not s:find('[?|&]') and not s:match('^sil%a*!') }
    if vim.tbl_contains({ 'if', 'elseif', 'while', 'return', 'let', 'for', 'const', 'call', 'execute', 'exe', 'eval', 'echo' }, word) then
      trace_expr(n, s:sub(#word + 1), sub)
    elseif s:match('^%u') and not s:match('^%u%w*%s*[=.%[(]') then
      trace_ex(n, s, sub)
    elseif s:match('^!') then
      trace_program(n, s:sub(2), sub.sure)
    end
  end
  for _, st in ipairs(stmts) do
    local s = vim.trim(st.s)
    local word = s:match('^(%a+)') or ''
    local cond, tail = s:match('^if%s+(.-)%s+|%s+(.-)%s*|%s*en%a*$')
    if cond then
      -- 1 行の if
      local v = static(cond, ctx)
      if state() ~= false and v ~= false then
        visit(tail, ctx.sure and state() and v == true and not returned)
        if tail:match('^return') then
          if state() and v == true then
            break
          end
          returned = true
        end
      end
    elseif word == 'if' or word == 'while' or word == 'for' or word == 'try' then
      local v ---@type boolean?
      if word == 'if' then
        v = static(s:sub(3), ctx)
        if v == nil and state() ~= false then
          visit(s, ctx.sure and state() and not returned)
        end
      elseif state() ~= false then
        visit(s, false)
      end
      stack[#stack + 1] = { live = v, taken = v }
    elseif (word == 'else' or word == 'elseif') and #stack > 0 then
      local top = stack[#stack]
      if top.taken == true then
        top.live = false
      else
        local v = true ---@type boolean?
        if word == 'elseif' then
          v = static(s:sub(7), ctx)
        end
        top.live = top.taken == nil and v ~= false and nil or v
        if top.taken == nil and v == false then
          top.live = false
        elseif top.taken == false then
          top.taken = v
        end
      end
    elseif word == 'catch' and #stack > 0 then
      stack[#stack].live = nil
    elseif word:match('^end') or word == 'en' then
      stack[#stack] = nil
    elseif state() ~= false then
      visit(s, ctx.sure and state() and not returned)
      if word == 'return' then
        if state() then
          break
        end
        returned = true
      end
    end
  end
end

--- 使えない・怪しい先だけを残す。関数の中身は長くなるため。
local function prune(n)
  n.children = vim.iter(n.children):filter(function(c)
    return M.worst(c) == 'broken' or M.worst(c) == 'warn'
  end):totable()
end

---@param name string <SNR> 付き、または # や大文字始まりの名前
function trace_function(parent, name, ctx)
  local n = push(parent, node('function', name .. '()'))
  if ctx.seen[name] or ctx.depth > MAX_DEPTH then
    return n
  end
  ctx.seen[name] = true
  local sid = tonumber(name:match('^<SNR>(%d+)_'))
  -- s: 関数を、まだ読み込まれていないファイルの中で探す
  local own = name:match('^s:') and ctx.file or sid and H.script(sid)
  local short = name:match('^s:(.+)') or name:match('^<SNR>%d+_(.+)')
  if vim.fn.exists('*' .. name) == 1 then
    n.file, n.lnum = last_set('function ' .. name)
  elseif own and short then
    for i, l in ipairs(lines_of(own) or {}) do
      if l:match('^%s*let%s+s:' .. escape(short) .. '%s*=') then
        n.status, n.note, n.file, n.lnum = 'unknown', tr('変数に入った関数'), own, i
        return n
      elseif l:match('^%s*fu%a*!?%s+s:' .. escape(short) .. '%s*%(') or l:match('^%s*fu%a*!?%s+<SID>' .. escape(short) .. '%s*%(') then
        n.file, n.lnum = own, i
        break
      end
    end
    if not n.lnum then
      n.status, n.note, n.file = ctx.sure and 'broken' or 'warn', tr('定義されていない'), own
      return n
    end
    if sid then
      n.status, n.note = 'warn', tr('定義はファイルにあるが、読み込まれなかった')
      return n
    end
  elseif name:find('#') then
    local rel = 'autoload/' .. name:gsub('#[^#]*$', ''):gsub('#', '/')
    local file, plugin = find_runtime({ rel .. '.vim', rel .. '.lua' })
    if not file then
      n.status = ctx.sure and 'broken' or 'warn'
      n.note = rel .. tr('.vim が runtimepath にない')
      return n
    end
    n.file = file
    if plugin then
      n.status, n.note = 'unknown', (tr('プラグイン %s はまだ読み込まれていない (遅延読み込み)')):format(plugin)
    end
    if file:match('%.lua$') then
      return n
    end
    local pat = '^%s*fu%a*!?%s+' .. escape(name) .. '%s*%('
    for i, l in ipairs(lines_of(file) or {}) do
      if l:match(pat) then
        n.lnum = i
        break
      end
    end
    if not n.lnum then
      local dynamic = vim.iter(lines_of(file) or {}):any(function(l)
        return l:find(name, 1, true) ~= nil
      end)
      n.status = dynamic and 'unknown' or (ctx.sure and 'broken' or 'warn')
      n.note = tr('ファイルはあるが、この名前の定義が見つからない')
      return n
    end
  else
    n.status, n.note = ctx.sure and 'broken' or 'warn', tr('定義されていない')
    return n
  end
  if n.file and n.lnum then
    trace_body(n, n.file, n.lnum, { sid = H.sid(n.file), file = n.file, depth = ctx.depth, seen = ctx.seen, sure = ctx.sure })
    prune(n)
  end
  return n
end

--------------------------------------------------------------------------------
-- Lua

local function module_exists(mod)
  if package.loaded[mod] ~= nil or package.preload[mod] then
    return true
  end
  local rel = 'lua/' .. mod:gsub('%.', '/')
  local file, plugin = find_runtime({ rel .. '.lua', rel .. '/init.lua' })
  if file then
    return true, plugin
  end
  local top = rel:match('^lua/[^/]+')
  return package.searchpath(mod, package.path .. ';' .. package.cpath) ~= nil
    or #vim.api.nvim_get_runtime_file(top .. '.so', false) > 0
    or #vim.api.nvim_get_runtime_file(top .. '.dll', false) > 0
end

---@param code string
function trace_lua(parent, code, ctx)
  code = code:gsub('%-%-[^\n]*', '')
  local guarded = code:find('pcall') ~= nil or code:find('%f[%w]if%f[%W]') ~= nil
  local sub = { sid = nil, depth = ctx.depth + 1, seen = ctx.seen, sure = ctx.sure and not guarded }
  local bad = sub.sure and 'broken' or 'warn'
  for mod in code:gmatch('require%s*%(?%s*[\'"]([%w_.%-]+)[\'"]') do
    if not ctx.seen['lua ' .. mod] then
      ctx.seen['lua ' .. mod] = true
      local ok, plugin = module_exists(mod)
      if not ok then
        push(parent, node('lua', ("require('%s')"):format(mod), bad, tr('モジュールが見つからない')))
      elseif plugin then
        push(parent, node('lua', ("require('%s')"):format(mod), 'unknown', (tr('プラグイン %s はまだ読み込まれていない (遅延読み込み)')):format(plugin)))
      end
    end
  end
  for cmd in code:gmatch('vim%.cmd%s*%(?%s*[\'"]([^\'"\n]+)[\'"]') do
    trace_ex(parent, cmd, sub)
  end
  for cmd in code:gmatch('vim%.cmd%.(%u[%w]*)') do
    trace_ex(parent, cmd, sub)
  end
  for fn in code:gmatch('vim%.fn%[%s*[\'"]([%w_#]+)[\'"]%s*%]') do
    if fn:find('#') then
      trace_function(parent, fn, sub)
    end
  end
end

function M.callback(parent, fn, ctx)
  local info = debug.getinfo(fn, 'S')
  local file = info.source:match('^@(.+)')
  local n = push(parent, node('lua', 'function()'))
  if not file and ctx.at and info.source:sub(1, 1) == ':' then
    local l = lines_of(ctx.at.file)
    local first = H.heredoc(ctx.at.file, ctx.at.lnum)
    n.file, n.lnum = ctx.at.file, first and first + info.linedefined or ctx.at.lnum
    if l then
      trace_lua(n, table.concat(vim.list_slice(l, n.lnum, n.lnum + info.lastlinedefined - info.linedefined), '\n'), ctx)
    end
    return n
  end
  if not file then
    n.note = info.source:sub(1, 1) == ':' and tr('Vim script の中の Lua') or nil
    local text = info.source:sub(1, 1) == ':' and '' or info.source
    trace_lua(n, text, ctx)
    return n
  end
  if file:find('^vim/') then
    n.text = file
    return n
  end
  n.file, n.lnum = H.norm(file), info.linedefined
  if n.file:find('/lazy/core/handler/', 1, true) then
    n.status, n.note = 'unknown', tr('押したときに lazy.nvim がプラグインを読み込む')
    return n
  end
  local l = lines_of(n.file)
  if l and info.linedefined > 0 then
    trace_lua(n, table.concat(vim.list_slice(l, info.linedefined, info.lastlinedefined), '\n'), ctx)
  end
  return n
end

--------------------------------------------------------------------------------
-- Ex コマンド

local function user_commands()
  local all = vim.api.nvim_get_commands({})
  for k, v in pairs(vim.api.nvim_buf_get_commands(0, {})) do
    if type(k) == 'string' then
      all[k] = v
    end
  end
  return all
end
M.user_commands = user_commands

---@param parent tuner.Node
---@param line string
function trace_ex(parent, line, ctx)
  line = vim.trim(line)
  if line == '' or ctx.depth > MAX_DEPTH then
    return
  end
  local ok, p = pcall(vim.api.nvim_parse_cmd, line, {})
  local silent = line:match('^sil%a*!') ~= nil
  if not ok then
    ctx = silent and vim.tbl_extend('force', ctx, { sure = false }) or ctx
    local err = tostring(p):match('E%d+:.*') or tostring(p)
    if err:match('^E492') then
      local name = line:match('(%u%w*)') or line
      local n = push(parent, node('command', ':' .. line, ctx.sure and 'broken' or 'warn', tr('コマンドが存在しない')))
      for i, t in ipairs(ctx.file and lines_of(ctx.file) or {}) do
        if t:match('^%s*com%a*!?%s.*%f[%w]' .. name .. '%f[%W]') then
          n.status, n.file, n.lnum, n.note = 'unknown', ctx.file, i, tr('必要なときだけ定義されるコマンド')
          return
        end
      end
      for _, l in ipairs(lazies()) do
        for _, f in ipairs(vim.fn.globpath(l.dir, 'plugin/**/*.vim', true, true)) do
          for i, t in ipairs(lines_of(f) or {}) do
            if t:match('^%s*com%a*!?%s.*%f[%w]' .. name .. '%f[%W]') then
              n.status, n.file, n.lnum = 'unknown', H.norm(f), i
              n.note = (tr('プラグイン %s はまだ読み込まれていない')):format(l.name)
              return
            end
          end
        end
      end
    elseif err:match('^E47[17]') or err:match('^E488') or err:match('^E481') then
      push(parent, node('command', ':' .. line, ctx.sure and 'broken' or 'warn', tr('引数の付け方が合わない (') .. vim.trim(err) .. ')'))
    else
      push(parent, node('command', ':' .. line, 'unknown', tr('解析できない')))
    end
    return
  end
  local sub = { sid = ctx.sid, file = ctx.file, depth = ctx.depth + 1, seen = ctx.seen, sure = ctx.sure, loose = ctx.loose }
  if p.mods and p.mods.emsg_silent then
    sub.sure = false -- silent! は失敗しても先へ進む
  end
  local args = table.concat(p.args or {}, ' ')
  if p.cmd:match('^%u') then
    local n = M.command(parent, p.cmd, args, sub)
    local def = user_commands()[p.cmd]
    if def and not ctx.loose and n.status == 'ok' then
      local why
      if def.nargs == '0' and #p.args > 0 then
        why = args:match('^|') and tr('-bar がないので、| の後ろが引数になって失敗する') or tr('引数を取らないコマンドに引数を付けている')
      elseif (def.nargs == '1' or def.nargs == '+') and #p.args == 0 then
        why = tr('引数が必要')
      end
      if why then
        n.status, n.note = sub.sure and 'broken' or 'warn', why
      end
    end
  elseif p.cmd == 'call' or p.cmd == 'eval' then
    trace_expr(parent, args, sub)
  elseif p.cmd == 'execute' then
    trace_expr(parent, args, sub)
    push(parent, node(tr('実行時'), ':execute ' .. args, 'unknown', tr('実行時に組み立てるコマンド')))
  elseif p.cmd == '!' then
    push(parent, node('command', ':' .. line))
    trace_program(parent, args, sub.sure)
  elseif p.cmd == 'lua' then
    local n = push(parent, node('lua', args))
    trace_lua(n, args, sub)
  elseif p.cmd:match('^py') or p.cmd == 'ruby' or p.cmd == 'perl' then
    local has = p.cmd:match('^py') and 'python3' or p.cmd
    push(parent, node('command', ':' .. p.cmd, vim.fn.has(has) == 1 and 'ok' or 'broken', vim.fn.has(has) == 0 and has .. tr(' の provider がない') or nil))
  elseif p.cmd == 'if' or p.cmd == 'let' or p.cmd == 'echo' or p.cmd == 'echomsg' then
    trace_expr(parent, args, sub)
  else
    push(parent, node('command', ':' .. line))
  end
  if p.nextcmd and p.nextcmd ~= '' then
    if p.cmd == 'if' then
      sub.sure = false
    end
    trace_ex(parent, p.nextcmd, sub)
  end
end

local PLACEHOLDER = {
  ['q-args'] = "''", ['f-args'] = '', args = '', bang = '', line1 = '1', line2 = '1',
  range = '0', count = '0', reg = '', register = '', mods = '', ['q-mods'] = "''", ['q-bang'] = "''", ['q-reg'] = "''", lt = '<',
}

function M.command(parent, name, _, ctx)
  local n = push(parent, node('command', ':' .. name))
  local c = user_commands()[name]
  if not c then
    n.status, n.note = 'broken', tr('コマンドが存在しない')
    return n
  end
  if ctx.seen[':' .. name] then
    return n
  end
  ctx.seen[':' .. name] = true
  if H.commands[name] then
    n.file, n.lnum = H.commands[name].file, H.commands[name].lnum
  else
    n.file, n.lnum = last_set('command ' .. name)
  end
  if type(c.callback) == 'function' then
    M.callback(n, c.callback, ctx)
    return n
  end
  if (c.definition or '') == '' then
    n.note = tr('Lua の関数')
    return n
  end
  c.definition = c.definition:gsub('\128\253R', '<SNR>')
  n.text = ':' .. name .. ' → ' .. c.definition
  if c.definition:find('dein#autoload#_on_cmd', 1, true) then
    n.status, n.note = 'unknown', tr('使ったときに dein がプラグインを読み込む')
    return n
  end
  local def = c.definition:gsub('<([%w%-]+)>', function(w)
    return PLACEHOLDER[w:lower()]
  end)
  local sid = c.script_id and c.script_id > 0 and c.script_id or tonumber(c.definition:match('<SNR>(%d+)_'))
  trace_ex(n, def, { sid = sid, depth = ctx.depth + 1, seen = ctx.seen, sure = ctx.sure, loose = true })
  return n
end

--------------------------------------------------------------------------------
-- マップ

--- rhs の中のコマンドラインを取り出す。
---@return {cmd:string, open:boolean}[]
local function cmdlines(rhs, mode)
  local out = {}
  local s = rhs:gsub('<[Bb]ar>', '|'):gsub('<[Cc][Rr]>', '\r'):gsub('<[Ee]nter>', '\r'):gsub('<[Rr]eturn>', '\r')
    :gsub('<[Ss]pace>', ' '):gsub('<[Cc]%-[Uu]>', '\21'):gsub('<[Ee]sc>', '\27'):gsub('<[Cc]%-[Oo]>', '\15')
    :gsub('<[Cc]%-\\><[Cc]%-[NnOo]>', '\27'):gsub('<[Cc]%-[Cc]>', '\27'):gsub('<lt>', '<'):gsub('<[Cc]md>', '\1')
  local i, at_start = 1, not mode:match('[ict]')
  while i <= #s do
    local c = s:sub(i, i)
    if c == '\1' or (c == ':' and at_start) then
      local e = s:find('\r', i, true)
      local cmd = s:sub(i + 1, (e or #s + 1) - 1):gsub('^\21', ''):gsub("^'<,'>", '')
      if not e and cmd:find('<') and cmd:find('<[Ll]eft>') then
        cmd = cmd:gsub('<[Ll]eft>', '')
      end
      out[#out + 1] = { cmd = cmd, open = e == nil }
      if not e then
        break
      end
      i, at_start = e, not mode:match('[ict]') or c == ':'
    elseif c == '\27' or c == '\15' then
      at_start = true
    elseif not c:match('[%d"]') then
      at_start = false
    end
    i = i + 1
  end
  return out
end
M.cmdlines = cmdlines

---@param m table maparg() の辞書
---@param mode string
---@return tuner.Node
function M.map(m, mode, ctx)
  ctx = ctx or { depth = 0, seen = {}, sure = true }
  local rhs = m.rhs or ''
  local n = node('map', H.show(m.lhsraw) .. ' → ' .. (m.callback and (tr('Lua の関数') .. (m.desc and ' (' .. m.desc .. ')' or '')) or rhs == '' and '<Nop>' or rhs))
  n.file, n.lnum = H.script(m.sid), m.lnum > 0 and m.lnum or nil
  if not n.lnum then
    local ev = vim.iter(H.of(m.lhsraw, mode)):filter(function(e) return e.op == 'map' end):last()
    if ev then
      n.file, n.lnum = ev.file ~= '' and ev.file or nil, ev.lnum > 0 and ev.lnum or nil
    end
  end
  local def = H.defaults[mode .. m.lhsraw]
  if def and def.sid == m.sid and def.lnum == m.lnum and def.rhs == m.rhs and def.callback == m.callback then
    n.note, n.default = tr('Neovim の標準'), true
    return n
  end
  if ctx.seen['map ' .. mode .. m.lhsraw] or ctx.depth > MAX_DEPTH then
    return n
  end
  ctx.seen['map ' .. mode .. m.lhsraw] = true
  if m.callback then
    M.callback(n, m.callback, vim.tbl_extend('force', ctx, { at = n.file and n.lnum and { file = n.file, lnum = n.lnum } or nil }))
    return n
  end
  if rhs == '' then
    n.note = tr('わざと無効にしている')
    n.nop = true
    return n
  end
  local sub = { sid = m.sid > 0 and m.sid or nil, depth = ctx.depth + 1, seen = ctx.seen, sure = ctx.sure }
  if rhs:find('dein#autoload#_on_map', 1, true) then
    n.status, n.note = 'unknown', tr('押したときに dein がプラグインを読み込む')
    return n
  end
  if m.expr == 1 then
    trace_expr(n, rhs, sub)
    for plug in rhs:gmatch('\\<([Pp]lug>%b())') do
      M.plug(n, '<' .. plug, mode, { sid = sub.sid, depth = sub.depth, seen = sub.seen, sure = false })
    end
    return n
  end
  local lines = cmdlines(rhs, mode)
  for _, c in ipairs(lines) do
    if c.open then
      -- 入力待ちで止まる。先頭のコマンド名だけを見る
      local name = not c.cmd:match('^%s*<%a') and c.cmd:match('^%s*[%%%d,.$\'<>]*%s*(%u%w*)')
      if name then
        M.command(n, name, '', sub)
      end
    else
      -- <C-r><C-w> などの特別なキーは、文字に置き換えて構文だけを見る
      local cmd = c.cmd:gsub('<SID>', 's:'):gsub('<[CMSA]%-.->', 'x')
      if not cmd:match('^%s*x') and not cmd:match('^%s*<') then
        trace_ex(n, cmd, sub)
      end
    end
  end
  local first = true
  for plug in rhs:gmatch('<[Pp]lug>[^<%s]*') do
    if not first then
      -- 前の <Plug> でモードが変わっているかもしれない
      local found = vim.iter(H.MODES):find(function(o)
        return vim.fn.maparg(plug, o) ~= ''
      end)
      if found then
        goto continue
      end
    end
    first = false
    if m.noremap == 1 and m.script ~= 1 then
      push(n, node('map', plug, 'broken', tr('noremap なので <Plug> の先に進まない。nmap などにする')))
    else
      M.plug(n, plug, mode, sub)
    end
    ::continue::
  end
  local sid_map = rhs:match('^<SID>[^<%s]+$')
  if sid_map and sub.sid and vim.fn.maparg((sid_map:gsub('<SID>', '<SNR>' .. sub.sid .. '_')), mode) == '' then
    push(n, node('map', sid_map, 'broken', tr('割り当てがない')))
  end
  if m.noremap == 0 and #lines == 0 and not rhs:find('<[Pp]lug>') and not sid_map then
    local nextmap = H.get(rhs, mode)
    if nextmap.lhs and nextmap.lhsraw ~= m.lhsraw then
      push(n, M.map(nextmap, mode, sub))
    end
  end
  return n
end

function M.plug(parent, plug, mode, ctx)
  local target = H.get(plug, mode)
  if target.lhs then
    return push(parent, M.map(target, mode, ctx))
  end
  -- 後ろに続きのキーがあるとき (<Plug>(x)gv など) は括弧までで探す
  local short = plug:match('^<[Pp]lug>%b()')
  if short and short ~= plug then
    return M.plug(parent, short, mode, ctx)
  end
  local others = vim.iter(H.MODES):filter(function(o)
    return vim.fn.maparg(plug, o) ~= ''
  end):totable()
  local n = push(parent, node('map', plug, ctx.sure and 'broken' or 'warn', tr('割り当てがない')))
  if #others > 0 then
    n.note = (tr('このモードにはない (あるのは %s)')):format(table.concat(others, ', '))
    return n
  end
  for _, l in ipairs(lazies()) do
    for _, f in ipairs(vim.fn.globpath(l.dir, 'plugin/**/*.vim', true, true)) do
      for i, t in ipairs(lines_of(f) or {}) do
        if t:find(plug, 1, true) then
          n.status, n.file, n.lnum = 'unknown', H.norm(f), i
          n.note = (tr('プラグイン %s はまだ読み込まれていない')):format(l.name)
          return n
        end
      end
    end
  end
  return n
end

function M.func(name)
  local root = node('root', '')
  trace_function(root, name, { depth = 0, seen = {}, sure = true })
  return root.children[1]
end

--- 式の先をたどる。
function M.expression(text, sid)
  local root = node('expr', text)
  trace_expr(root, text, { sid = sid and sid > 0 and sid or nil, file = H.script(sid), depth = 0, seen = {}, sure = true })
  return root
end

--- Ex コマンド 1 行の先をたどる。
function M.ex(line, sid, file)
  local root = node('command', line)
  line = line:gsub('<SID>', 's:'):gsub('<(%a[%w%-]*)>', { afile = 'x', amatch = 'x', abuf = '1' })
  trace_ex(root, line, { sid = sid, file = file, depth = 0, seen = {}, sure = true })
  return root
end

function M.cmd(name)
  local root = node('root', '')
  return M.command(root, name, '', { depth = 0, seen = {}, sure = true })
end

return M
