--- autocmd が呼ぶ先と、二重の登録を調べる。
local H, tr, T, owner = ...
local M = {}

---@return {group:string, event:string, pattern:string, cmd:string, file?:string, lnum?:integer}[]
local function list()
  local out = {}
  local group, event, pattern
  for _, line in ipairs(vim.split(vim.fn.execute('verbose autocmd'), '\n')) do
    local file, lnum = line:match('^\tLast set from (.-) line (%d+)$')
    if file then
      local last = out[#out]
      if last then
        last.file, last.lnum = H.norm(vim.fn.expand(file)), tonumber(lnum)
      end
    elseif line:match('^%S') and not line:match('^%-%-%-') then
      group, event = line:match('^(.-)  (%a+)$')
      if not group then
        group, event = '', line:match('^(%a+)$')
      end
    elseif line:match('^    %S') then
      local p, cmd = line:match('^    (%S+)%s+(.+)$')
      pattern = p or vim.trim(line)
      if cmd then
        out[#out + 1] = { group = group, event = event, pattern = pattern, cmd = cmd }
      end
    elseif line:match('^     +%S') and event then
      out[#out + 1] = { group = group, event = event, pattern = pattern, cmd = vim.trim(line) }
    end
  end
  return out
end

function M.check()
  local out = { count = 0, mine = 0, broken = {}, doubled = {} }
  local seen, broken = {}, {}
  for _, a in ipairs(list()) do
    if a.event then
      out.count = out.count + 1
      a.owner = owner(a.file)
      if a.owner == 'user' then
        out.mine = out.mine + 1
      end
      local where = (a.file or '') .. ':' .. (a.lnum or 0)
      if a.file and not a.cmd:match('^<Lua') then
        local id = where .. a.cmd
        if not broken[id] then
          local n = T.ex(a.cmd, H.sid(a.file), a.file)
          local w = T.worst(n)
          broken[id] = { w = w, item = { group = a.group, events = { a.event }, pattern = a.pattern, cmd = a.cmd, file = a.file, lnum = a.lnum, owner = a.owner, worst = w, culprit = T.culprit(n) } }
          if w == 'broken' or w == 'warn' then
            table.insert(out.broken, broken[id].item)
          end
        elseif not vim.tbl_contains(broken[id].item.events, a.event) then
          table.insert(broken[id].item.events, a.event)
        end
        local key = table.concat({ a.group, a.event, a.pattern, a.cmd }, '\0')
        local s = seen[key]
        if not s then
          seen[key] = { group = a.group, pattern = a.pattern, cmd = a.cmd, places = { { file = a.file, lnum = a.lnum } }, times = 1, events = { a.event }, owner = a.owner }
        else
          s.times = s.times + 1
          if not vim.iter(s.places):any(function(p) return p.file == a.file and p.lnum == a.lnum end) then
            table.insert(s.places, { file = a.file, lnum = a.lnum })
          end
        end
      end
    end
  end
  -- 同じ行がイベントごとに並ぶので、まとめる
  local merged = {}
  for _, s in vim.spairs(seen) do
    if s.times > 1 then
      local id = s.places[1].file .. s.places[1].lnum .. s.cmd .. s.pattern
      if merged[id] then
        table.insert(merged[id].events, s.events[1])
        merged[id].times = math.max(merged[id].times, s.times)
      else
        merged[id] = s
        table.insert(out.doubled, s)
      end
    end
  end
  table.sort(out.doubled, function(a, b) return a.places[1].lnum < b.places[1].lnum end)
  return out
end

return M
