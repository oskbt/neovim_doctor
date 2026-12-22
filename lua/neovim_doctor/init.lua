--- :NeovimDoctor — cli.lua を裏で動かし、結果をバッファに出す。
local M = {}

local here = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h'))
local ns = vim.api.nvim_create_namespace('neovim_doctor')
local COLORS = {
  ['1'] = 'Title', ['2'] = 'Comment', ['31'] = 'DiagnosticError', ['32'] = 'DiagnosticOk',
  ['33'] = 'DiagnosticWarn', ['36'] = 'DiagnosticInfo',
}
local locations = {} ---@type table<integer, table<integer, {file:string, lnum:integer}>>

--- 色の指定を取り除き、範囲と「ファイル:行」を返す。
---@return string text, {from:integer, to:integer, hl:string}[] marks, {file:string, lnum:integer}? loc
local function decode(line)
  local text, marks, loc = '', {}, nil
  local pos, open, hl = 1, 0, nil
  while true do
    local s, e, code = line:find('\27%[(%d+)m', pos)
    text = text .. line:sub(pos, (s or #line + 1) - 1)
    if not s then
      break
    end
    if code == '0' then
      if hl then
        marks[#marks + 1] = { from = open, to = #text, hl = hl }
        local file, lnum = text:sub(open + 1):match('^(.+):(%d+)$')
        if hl == COLORS['2'] and file then
          loc = { file = vim.fn.expand(vim.fn.fnameescape(file)), lnum = tonumber(lnum) }
        end
      end
      hl = nil
    else
      open, hl = #text, COLORS[code]
    end
    pos = e + 1
  end
  return text, marks, loc
end

local function show(buf, output)
  local lines, all = {}, {}
  locations[buf] = {}
  for i, line in ipairs(vim.split(vim.trim(output:gsub('\r', '')), '\n')) do
    local text, marks, loc = decode(line)
    lines[i], all[i] = text, marks
    locations[buf][i] = loc
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, marks in ipairs(all) do
    for _, m in ipairs(marks) do
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, m.from, { end_col = m.to, hl_group = m.hl })
    end
  end
end

--- カーソル行にある場所を、前のウィンドウで開く。
local function jump(buf)
  local loc = (locations[buf] or {})[vim.api.nvim_win_get_cursor(0)[1]]
  if not loc or vim.fn.filereadable(loc.file) == 0 then
    return
  end
  vim.cmd.wincmd('p')
  if vim.api.nvim_get_current_buf() == buf then
    vim.cmd('aboveleft split')
  end
  vim.cmd.edit(vim.fn.fnameescape(loc.file))
  pcall(vim.api.nvim_win_set_cursor, 0, { loc.lnum, 0 })
  vim.cmd('normal! zvzz')
end

local function open()
  local buf = vim.fn.bufnr('^neovim_doctor://result$')
  if buf == -1 then
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, 'neovim_doctor://result')
    vim.bo[buf].filetype = 'neovim_doctor'
    vim.keymap.set('n', '<CR>', function() jump(buf) end, { buf = buf, nowait = true, desc = 'neovim_doctor: open the location' })
    vim.keymap.set('n', 'q', '<Cmd>close<CR>', { buf = buf, nowait = true, desc = 'neovim_doctor: close' })
  end
  local win = vim.fn.bufwinid(buf)
  if win == -1 then
    vim.cmd('botright split')
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    vim.wo[win][0].wrap = false
    vim.wo[win][0].number = false
  end
  vim.api.nvim_set_current_win(win)
  return buf
end

local job ---@type vim.SystemObj?

---@param args string[]
function M.run(args)
  local lang = dofile(here .. '/i18n.lua').lang(vim.g.neovim_doctor_lang)
  local cmd = { vim.v.progpath, '-l', here .. '/cli.lua' }
  vim.list_extend(cmd, args)
  vim.list_extend(cmd, { '--color', '--lang', lang })
  local file = vim.api.nvim_buf_get_name(0)
  if args[1] == 'key' and vim.bo.buftype == '' and vim.fn.filereadable(file) == 1
    and not vim.tbl_contains(args, '-f') and not vim.tbl_contains(args, '--file') then
    -- 今のファイルだけの割り当ても見えるように
    vim.list_extend(cmd, { '-f', file })
  end
  if job then
    job:kill('sigterm')
  end
  local buf = open()
  show(buf, lang == 'ja' and '設定を読み込んで調べています…' or 'Loading the config and checking…')
  local this
  this = vim.system(cmd, { text = true }, vim.schedule_wrap(function(r)
    if job ~= this then
      return -- あとから実行したものに譲る
    end
    job = nil
    if vim.api.nvim_buf_is_valid(buf) then
      show(buf, r.stdout ~= '' and r.stdout or r.stderr)
    end
  end))
  job = this
end

local SUB = { 'key', 'command', 'function', 'options', 'autocmds', 'features', 'help', 'ssh' }
local KINDS = { 'keys', 'commands', 'functions', 'options', 'events', 'lua', 'api' }

function M.complete(lead, line)
  local words = vim.split(vim.trim(line:sub(1, #line - #lead)), '%s+')
  local list = {}
  if #words == 1 then
    list = SUB
  elseif words[2] == 'help' then
    list = KINDS
  elseif words[2] == 'key' and #words == 2 then
    return vim.fn.getcompletion(lead, 'mapping')
  elseif words[2] == 'command' then
    return vim.fn.getcompletion(lead, 'command')
  elseif words[2] == 'function' then
    return vim.fn.getcompletion(lead, 'function')
  end
  return vim.iter(list):filter(function(s) return vim.startswith(s, lead) end):totable()
end

return M
