-- Screenplay mode: tab stops and element flow on the screenplay margins.
-- Design and rationale: doc/screenplay.md. The leading spaces on a line are
-- its element; nothing is stored beside the text.

local M = {}

local TW = 60 -- text width on the screenplay preset (1.5" / 1" margins)

-- indent from the left margin, wrap column (textwidth, 0 = none), uppercase
local EL = {
  action = { indent = 0, wrap = 0 },
  scene = { indent = 0, wrap = 0, upper = true },
  shot = { indent = 0, wrap = 0, upper = true },
  dialogue = { indent = 10, wrap = 45 },
  paren = { indent = 16, wrap = 40 },
  character = { indent = 22, wrap = 0, upper = true },
  transition = { indent = 45, wrap = 0, upper = true },
}
M.elements = EL

-- Enter: next element, and whether a blank line goes between.
local NEXT = {
  scene = { "action", true },
  action = { "action", true },
  shot = { "action", true },
  character = { "dialogue", false },
  paren = { "dialogue", false },
  dialogue = { "action", true },
  transition = { "scene", true },
}

-- Tab on an empty line.
local CYCLE = { "action", "character", "transition", "scene", "shot" }

local ns = vim.api.nvim_create_namespace("platen.screenplay")
local attached = {} -- buf -> saved options

local function bufnr(b)
  return (b == nil or b == 0) and vim.api.nvim_get_current_buf() or b
end

local HEADINGS = { "int", "ext", "est", "int./ext", "int/ext", "i/e" }
local function is_heading(text)
  local t = text:lower()
  for _, h in ipairs(HEADINGS) do
    local nxt = t:sub(#h + 1, #h + 1)
    if t:sub(1, #h) == h and (nxt == "." or nxt == " ") then
      return true
    end
  end
  return false
end

-- Element chosen with Tab for an indent-0 line (scene or shot), kept as an
-- extmark so it follows the line when lines are added above it.
local picks = {} -- buf -> { [extmark id] = element }

local function chosen(buf, l)
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { l - 1, 0 }, { l - 1, -1 }, {})) do
    local el = picks[buf] and picks[buf][m[1]]
    if el then
      return el
    end
  end
end

local function choose(buf, l, el)
  vim.api.nvim_buf_clear_namespace(buf, ns, l - 1, l)
  if el == "scene" or el == "shot" then
    picks[buf] = picks[buf] or {}
    picks[buf][vim.api.nvim_buf_set_extmark(buf, ns, l - 1, 0, { right_gravity = false })] = el
  end
end

local function rstrip(s)
  return (s:gsub("%s+$", ""))
end

-- Element of line l (1-based).
function M.element(buf, l)
  buf = bufnr(buf)
  local line = vim.api.nvim_buf_get_lines(buf, l - 1, l, false)[1] or ""
  local indent = #line:match("^ *")
  if indent >= 40 then
    return "transition"
  elseif indent >= 22 then
    return "character"
  elseif indent >= 16 then
    return "paren"
  elseif indent >= 10 then
    return "dialogue"
  end
  local text = vim.trim(line)
  if is_heading(text) then
    return "scene"
  end
  return chosen(buf, l) or "action"
end

local function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "ni", false) -- "i": before any keys still queued
end

local function set_line(buf, l, text)
  vim.api.nvim_buf_set_lines(buf, l - 1, l, false, { text })
end

-- Put the cursor at the end of line l (insert mode: past the last character).
local function to_end(l)
  local text = vim.api.nvim_get_current_line()
  vim.api.nvim_win_set_cursor(0, { l, #text })
end

local function blank_of(el)
  local s = string.rep(" ", EL[el].indent)
  return el == "paren" and (s .. "(") or s
end

-- textwidth follows the element under the cursor
local function sync(buf)
  local l = vim.api.nvim_win_get_cursor(0)[1]
  local w = EL[M.element(buf, l)].wrap
  if vim.bo[buf].textwidth ~= w then
    vim.bo[buf].textwidth = w
  end
end

-- Finish line l as element el: case, closing paren, flush-right transition.
local function finish(buf, l, el)
  local line = vim.api.nvim_buf_get_lines(buf, l - 1, l, false)[1]
  local text = vim.trim(line)
  if EL[el].upper then
    text = text:upper()
  end
  if el == "paren" and text ~= "" and not text:match("%)$") then
    text = text .. ")"
  end
  local indent = EL[el].indent
  if el == "transition" then
    indent = math.max(40, TW - vim.fn.strdisplaywidth(text))
  elseif el == "action" or el == "scene" or el == "shot" or el == "dialogue" or el == "paren" then
    indent = #line:match("^ *") -- keep what the writer typed (wrapped dialogue keeps its stop)
  end
  set_line(buf, l, string.rep(" ", indent) .. text)
end

local function empty(line, el)
  local t = vim.trim(line)
  return t == "" or (el == "paren" and t == "(")
end

function M.enter()
  if vim.fn.pumvisible() == 1 then
    return feed("<C-y>")
  end
  local buf = vim.api.nvim_get_current_buf()
  local l, c = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local el = M.element(buf, l)
  if empty(line, el) then
    if el ~= "action" then -- out of the element, onto an empty action line
      set_line(buf, l, "")
      local above = l > 1 and vim.api.nvim_buf_get_lines(buf, l - 2, l - 1, false)[1] or ""
      if vim.trim(above) ~= "" then -- Fountain: action after a speech needs a blank line
        vim.api.nvim_buf_set_lines(buf, l, l, false, { "" })
        l = l + 1
      end
      choose(buf, l, "action")
      to_end(l)
      return sync(buf)
    end
    return feed("<CR>")
  end
  if c < #rstrip(line) then
    return feed("<CR>") -- mid-line: split as usual
  end
  finish(buf, l, el)
  local nxt, gap = unpack(NEXT[el])
  local new = gap and { "", blank_of(nxt) } or { blank_of(nxt) }
  vim.api.nvim_buf_set_lines(buf, l, l, false, new)
  local nl = l + #new
  choose(buf, nl, nxt)
  to_end(nl)
  sync(buf)
end

local function cycle(dir)
  local buf = vim.api.nvim_get_current_buf()
  local l = vim.api.nvim_win_get_cursor(0)[1]
  local el = M.element(buf, l)
  local nxt
  if el == "dialogue" then
    nxt = "paren"
  elseif el == "paren" then
    nxt = "dialogue"
  else
    local i = 1
    for k, e in ipairs(CYCLE) do
      if e == el then
        i = k
      end
    end
    nxt = CYCLE[(i - 1 + dir) % #CYCLE + 1]
  end
  set_line(buf, l, blank_of(nxt))
  choose(buf, l, nxt)
  to_end(l)
  sync(buf)
end

function M.tab(dir)
  if vim.fn.pumvisible() == 1 then
    return feed(dir > 0 and "<C-n>" or "<C-p>")
  end
  local buf = vim.api.nvim_get_current_buf()
  local l, c = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local el = M.element(buf, l)
  if empty(line, el) then
    return cycle(dir)
  end
  if dir > 0 and el == "character" and c >= #rstrip(line) then
    finish(buf, l, el) -- STEEL<Tab> -> (
    vim.api.nvim_buf_set_lines(buf, l, l, false, { blank_of("paren") })
    to_end(l + 1)
    return sync(buf)
  end
  feed(dir > 0 and "<Tab>" or "<S-Tab>")
end

function M.is_attached(buf)
  return attached[bufnr(buf)] ~= nil
end

function M.attach(buf)
  buf = bufnr(buf)
  if attached[buf] then
    return
  end
  local bo = vim.bo[buf]
  attached[buf] = { textwidth = bo.textwidth, autoindent = bo.autoindent, formatoptions = bo.formatoptions,
    expandtab = bo.expandtab }
  bo.autoindent = true
  bo.expandtab = true
  bo.formatoptions = "tq" -- auto-wrap at textwidth; no 'l', so long lines wrap too
  local map = function(lhs, fn, desc)
    vim.keymap.set("i", lhs, fn, { buffer = buf, desc = "platen screenplay: " .. desc })
  end
  map("<CR>", M.enter, "end the element, go to the next")
  map("<Tab>", function() M.tab(1) end, "next element / parenthetical")
  map("<S-Tab>", function() M.tab(-1) end, "previous element")
  local group = vim.api.nvim_create_augroup("platen.screenplay." .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "InsertEnter", "CursorMovedI" }, {
    group = group, buffer = buf, callback = function() sync(buf) end,
  })
  vim.api.nvim_create_autocmd("InsertCharPre", {
    group = group, buffer = buf,
    callback = function()
      local l = vim.api.nvim_win_get_cursor(0)[1]
      local el = M.element(buf, l)
      if EL[el].upper then
        vim.v.char = vim.v.char:upper()
      elseif el == "action" then
        -- a scene heading announces itself: "int. " goes uppercase from here
        local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
        if is_heading(vim.trim(before) .. vim.v.char) then
          vim.v.char = vim.v.char:upper()
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd("InsertLeave", {
    group = group, buffer = buf, callback = function()
      local l = vim.api.nvim_win_get_cursor(0)[1]
      local el = M.element(buf, l)
      local line = vim.api.nvim_get_current_line()
      if line ~= "" and vim.trim(line) == "" then
        set_line(buf, l, "") -- a line of spaces is not blank to Fountain
      elseif EL[el].upper and line ~= line:upper() then
        set_line(buf, l, line:upper()) -- pasted text skips InsertCharPre
      end
    end,
  })
  -- A wrapped parenthetical hangs one column in, inside its "(".
  vim.api.nvim_create_autocmd("TextChangedI", {
    group = group, buffer = buf, callback = function()
      local l, c = unpack(vim.api.nvim_win_get_cursor(0))
      if l < 2 then
        return
      end
      local prev, line = unpack(vim.api.nvim_buf_get_lines(buf, l - 2, l, false))
      if #line:match("^ *") == 16 and line:sub(17, 17) ~= "(" and vim.trim(line) ~= ""
        and #prev:match("^ *") >= 16 and #prev:match("^ *") <= 17 and prev:find("(", 1, true)
        and not prev:find(")", 1, true) then
        set_line(buf, l, " " .. line)
        vim.api.nvim_win_set_cursor(0, { l, c + 1 })
      end
    end,
  })
  -- A buffer unloaded or reused by :edit loses its maps and options: forget it.
  vim.api.nvim_create_autocmd({ "BufUnload", "BufDelete", "BufWipeout" }, {
    group = group, buffer = buf, callback = function()
      attached[buf], picks[buf] = nil, nil
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })
  attached[buf].group = group
end

function M.detach(buf)
  buf = bufnr(buf)
  local saved = attached[buf]
  if not saved then
    return
  end
  attached[buf] = nil
  picks[buf] = nil
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
  pcall(vim.api.nvim_del_augroup_by_id, saved.group)
  for _, lhs in ipairs({ "<CR>", "<Tab>", "<S-Tab>" }) do
    pcall(vim.keymap.del, "i", lhs, { buffer = buf })
  end
  if vim.api.nvim_buf_is_valid(buf) then
    local bo = vim.bo[buf]
    bo.textwidth, bo.autoindent, bo.formatoptions, bo.expandtab =
      saved.textwidth, saved.autoindent, saved.formatoptions, saved.expandtab
  end
end

function M.toggle(buf)
  buf = bufnr(buf)
  if attached[buf] then
    M.detach(buf)
    return false
  end
  M.attach(buf)
  return true
end

return M
