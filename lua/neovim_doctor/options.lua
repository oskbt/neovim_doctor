--- オプションが、どこで何に変えられ、そのとおりに効くかを調べる。
local H, tr, T, owner = ...
local M = {}

local NAMES = { 'completefunc', 'omnifunc', 'operatorfunc', 'tagfunc', 'thesaurusfunc', 'quickfixtextfunc', 'findfunc' }
local EXPRS = { 'foldexpr', 'foldtext', 'indentexpr', 'includeexpr', 'formatexpr', 'diffexpr', 'patchexpr', 'charconvert', 'statusline', 'tabline', 'winbar', 'statuscolumn' }
--- 読み込みの道具や Neovim 自身が決めるもの
local INTERNAL = { runtimepath = true, packpath = true, shadafile = true, syntax = true, filetype = true, eventignore = true, buftype = true, cpoptions = true }

local function get(name)
  local ok, v = pcall(vim.api.nvim_get_option_value, name, { scope = 'global' })
  if not ok then
    v = vim.api.nvim_get_option_value(name, {})
  end
  return v
end

local function info(name)
  local ok, i = pcall(vim.api.nvim_get_option_info2, name, { scope = 'global' })
  return ok and i or vim.api.nvim_get_option_info2(name, {})
end

--- 最後に設定した場所
local function where(i)
  local file, lnum = H.script(i.last_set_sid), i.last_set_linenr
  if not file then
    local ev = vim.iter(H.option_events):filter(function(e) return e.name == i.name end):last()
    if ev then
      file, lnum = ev.file, ev.lnum
    end
  end
  return file, lnum
end

function M.check()
  local out = { changed = {}, problems = {}, overridden = {}, missing = {}, same = 0 }
  local place = {}
  for name in vim.spairs(vim.api.nvim_get_all_options_info()) do
    local i = info(name)
    if i.was_set and not INTERNAL[name] then
      local value = get(name)
      local file, lnum = where(i)
      place[name] = { file = file, lnum = lnum }
      if tostring(value) ~= tostring(i.default) then
        table.insert(out.changed, { name = name, value = tostring(value), default = tostring(i.default), file = file, lnum = lnum, owner = owner(file) })
      elseif owner(file) == 'user' then
        out.same = out.same + 1
      end
    end
  end

  -- 同じオプションを何度も設定している。+= などの追加は数えない
  local by_name = {}
  for _, e in ipairs(H.option_events) do
    if e.op == '=' and not e.scoped and owner(e.file) == 'user' then
      by_name[e.name] = by_name[e.name] or {}
      table.insert(by_name[e.name], e)
    end
  end
  for name, evs in vim.spairs(by_name) do
    local texts = {}
    for _, e in ipairs(evs) do
      texts[e.value] = true
    end
    if #evs > 1 and vim.tbl_count(texts) > 1 and not INTERNAL[name] then
      local p = place[name] or {}
      table.insert(out.overridden, { name = name, current = p, events = vim.tbl_map(function(e)
        return { text = e.text, file = e.file, lnum = e.lnum }
      end, evs) })
    end
  end

  -- この Neovim では何も起きないオプション
  for _, e in ipairs(H.option_events) do
    if e.gone and owner(e.file) == 'user' then
      table.insert(out.missing, { name = e.name, text = e.text, file = e.file, lnum = e.lnum })
    end
  end

  local function problem(name, note, level)
    local p = place[name] or {}
    table.insert(out.problems, { name = name, value = tostring(get(name)), note = note, level = level or 'broken', file = p.file, lnum = p.lnum, owner = p.file and owner(p.file) or 'nvim' })
  end

  -- 書き込めない場所
  for _, d in ipairs({ { 'undodir', 'undofile' }, { 'backupdir', 'backup' }, { 'directory', 'swapfile' } }) do
    if get(d[2]) and place[d[1]] then
      local ok = false
      for dir in get(d[1]):gmatch('[^,]+') do
        dir = vim.fn.expand((dir:gsub('[/\\]+$', '')))
        ok = ok or dir:match('^%.') ~= nil or vim.fn.filewritable(dir) == 2
      end
      if not ok then
        problem(d[1], tr('書き込めるフォルダがない'))
      end
    end
  end
  -- 読めないファイル
  for _, name in ipairs({ 'dictionary', 'thesaurus' }) do
    for f in get(name):gmatch('[^,]+') do
      if f ~= 'spell' and vim.fn.filereadable(vim.fn.expand(f)) == 0 then
        problem(name, tr('ファイルがない: ') .. f)
      end
    end
  end
  -- 関数や式
  local function traced(name, node)
    local w = node and T.worst(node)
    if w == 'broken' or w == 'warn' then
      local c = T.culprit(node)
      problem(name, c.text .. '  … ' .. (c.note or ''), w)
    end
  end
  for _, name in ipairs(NAMES) do
    local v = vim.fn.exists('+' .. name) == 1 and get(name) or ''
    if v ~= '' and place[name] then
      local f = v:match("^function%('([^']+)'%)$") or v
      if f:match('^[%w_#:]+$') and not f:match('^v:lua') then
        traced(name, T.func(f))
      end
    end
  end
  for _, name in ipairs(EXPRS) do
    local v = vim.fn.exists('+' .. name) == 1 and get(name) or ''
    if v ~= '' and place[name] then
      traced(name, T.expression(v, info(name).last_set_sid))
    end
  end
  -- set wildmenu! は反転なので、初めから有効な Neovim では無効になる
  for _, e in ipairs(H.option_events) do
    if owner(e.file) == 'user' and (e.text:match('^%a+!$') or e.text:match('^inv')) and get(e.name) == false and info(e.name).default == true
      and place[e.name] and place[e.name].lnum == e.lnum then
      problem(e.name, tr('! は反転。Neovim では初めから有効なので、無効になっている'))
    end
  end
  -- 組み合わせや値のせいで、期待どおりに働かないもの
  if get('smartcase') and not get('ignorecase') then
    problem('smartcase', tr("'ignorecase' が無効なので効かない"), 'warn')
  end
  if get('paste') then
    problem('paste', tr('有効のままだと、挿入モードの割り当て・省略形・自動インデントが効かない'))
  end
  if get('isfname'):find(',32', 1, true) or get('isfname'):find('32,', 1, true) == 1 then
    problem('isfname', tr('空白もファイル名とみなすので、gf や <C-x><C-f> が前後の語まで拾う'), 'warn')
  end
  if place.updatetime and get('updatetime') < 100 then
    problem('updatetime', tr('短すぎる。止まるたびに CursorHold とスワップの書き込みが走る'), 'warn')
  end
  if get('timeout') and get('timeoutlen') < 150 then
    problem('timeoutlen', tr('短すぎて、複数キーの割り当てを打ち切れない'), 'warn')
  end
  if place.shada and get('shada') == '' then
    problem('shada', tr('空なので、履歴・マーク・レジスタが次の起動に残らない'), 'warn')
  end
  if get('history') == 0 then
    problem('history', tr('コマンドと検索の履歴が残らない'), 'warn')
  end
  if get('undolevels') < 1 and place.undolevels then
    problem('undolevels', tr('元に戻せる回数がほとんどない'), 'warn')
  end
  if get('foldmethod') == 'expr' and (get('foldexpr') == '0' or get('foldexpr') == '') then
    problem('foldmethod', tr("'foldexpr' がないので、折りたたみができない"), 'warn')
  end
  if place.wildmode and not get('wildmenu') and get('wildmode'):find('full') then
    problem('wildmode', tr("'wildmenu' が無効なので、候補の一覧が出ない"), 'warn')
  end
  if get('clipboard') ~= '' then
    local ok, exe = pcall(vim.fn['provider#clipboard#Executable'])
    if not (ok and exe ~= '') then
      problem('clipboard', tr('クリップボードを扱うツールがない'))
    end
  end
  for _, name in ipairs({ 'makeprg', 'grepprg', 'equalprg', 'formatprg', 'keywordprg', 'shell' }) do
    local v = get(name)
    local exe = v:match('^"([^"]+)"') or v:match('^%S+')
    if place[name] and exe and exe ~= 'internal' and not exe:match('^:') and vim.fn.executable(exe) == 0 then
      problem(name, exe .. tr(' が PATH にない'))
    end
  end
  return out
end

return M
