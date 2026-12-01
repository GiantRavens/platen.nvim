-- Screenplay mode: tab stops and element flow on the screenplay margins.
-- Design and rationale: doc/screenplay.md. The leading spaces on a line are
-- its element; nothing is stored beside the text.

local M = {}

local TW = 60 -- text width on the screenplay preset (1.5" / 1" margins)

-- indent from the left margin, wrap column (0 = none), uppercase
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

-- Tab and Enter are expr maps: they answer with the keys a typist would have
-- pressed (<CR>, 0<C-d> to clear the indent, spaces to the stop, <C-t> to move
-- a line right). The insert is then ordinary typed text, so ".", macros and
-- typeahead replay it exactly. Nothing here edits the buffer directly.

local function blank_of(el)
  local s = string.rep(" ", EL[el].indent)
  return el == "paren" and (s .. "(") or s
end

-- Keys that turn the current, empty line into an empty `el` line.
local function become(line, el)
  local k = line:match("%(%s*$") and "<BS>" or ""
  return k .. "0<C-d>" .. blank_of(el)
end

-- Keys that open the next element below: a line, a blank line if wanted.
local function open(el, gap)
  return "<CR>" .. (gap and "<CR>" or "") .. "0<C-d>" .. blank_of(el)
end

-- Element picked for the line the cursor is about to land on (Enter after a
-- transition opens a scene heading). Applied by the first key typed there.
local pending = {} -- buf -> element

-- Keys that finish the current line as `el`: closing paren, flush-right
-- transition (shiftwidth is 1 in screenplay mode, so <C-t> is one column).
local function finish(buf, line, el)
  local text = vim.trim(line)
  local k = ""
  if el == "paren" and text ~= "" and not text:match("%)$") then
    k = ")"
    text = text .. ")"
  end
  if el == "transition" then
    local have = #line:match("^ *")
    local want = math.max(40, TW - vim.fn.strdisplaywidth(text))
    k = k .. string.rep(want > have and "<C-t>" or "<C-d>", math.abs(want - have))
  end
  if EL[el].upper and text ~= text:upper() then
    -- pasted text (typed text is uppercased as it goes); not part of "."
    local l = vim.api.nvim_win_get_cursor(0)[1]
    vim.schedule(function()
      local cur = vim.api.nvim_buf_get_lines(buf, l - 1, l, false)[1]
      if cur and vim.trim(cur):upper() == text:upper() then
        vim.api.nvim_buf_set_lines(buf, l - 1, l, false, { cur:upper() })
      end
    end)
  end
  return k
end

local function empty(line, el)
  local t = vim.trim(line)
  return t == "" or (el == "paren" and t == "(")
end

local function at_end(line, col)
  return col >= #rstrip(line)
end

function M.enter()
  if vim.fn.pumvisible() == 1 then
    return "<C-y>"
  end
  local buf = vim.api.nvim_get_current_buf()
  local l, c = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local el = M.element(buf, l)
  if empty(line, el) then
    if el == "action" then
      return "<CR>"
    end
    -- out of the element, onto an empty action line; Fountain wants a blank
    -- line between a speech and the action after it
    choose(buf, l, "action")
    local above = l > 1 and vim.api.nvim_buf_get_lines(buf, l - 2, l - 1, false)[1] or ""
    return become(line, "action") .. (vim.trim(above) ~= "" and "<CR>0<C-d>" or "")
  end
  if not at_end(line, c) then
    return "<CR>" -- mid-line: split as usual
  end
  local nxt, gap = unpack(NEXT[el])
  pending[buf] = nxt
  return finish(buf, line, el) .. open(nxt, gap)
end

function M.tab(dir)
  if vim.fn.pumvisible() == 1 then
    return dir > 0 and "<C-n>" or "<C-p>"
  end
  local buf = vim.api.nvim_get_current_buf()
  local l, c = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local el = M.element(buf, l)
  if empty(line, el) then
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
    choose(buf, l, nxt)
    return become(line, nxt)
  end
  if dir > 0 and el == "character" and at_end(line, c) then
    return finish(buf, line, el) .. open("paren", false) -- STEEL<Tab> -> (
  end
  return dir > 0 and "<Tab>" or "<S-Tab>"
end

-- Indent of a line Vim opens by itself (auto-wrap, o, a split): the line
-- above's, except inside an open parenthetical, which hangs one column in.
function M.indent(lnum)
  local prev = vim.fn.getline(lnum - 1)
  local pi = #prev:match("^ *")
  if (pi == 16 or pi == 17) and vim.trim(prev) ~= "" and not rstrip(prev):match("%)$") then
    return 17
  end
  return vim.trim(prev) == "" and 0 or pi
end

-- A Fountain file: a parenthetical must stay one line there, because Fountain
-- reads any line after a break inside one as dialogue.
function M.is_fountain(buf)
  buf = bufnr(buf)
  return vim.bo[buf].filetype == "fountain" or vim.api.nvim_buf_get_name(buf):match("%.fountain$") ~= nil
end

-- The right edge of each element. 'textwidth' is one number for the buffer,
-- and nothing runs between the keys of a "." replay to change it as the
-- replay moves from a character line to dialogue (Neovim 0.13 stopped running
-- InsertCharPre there). 'formatexpr' is asked at every typed character, in a
-- replay too, so the break is made here: textwidth is held at 1 only so that
-- Neovim asks. v:char is the character about to go in at the cursor.
function M.format()
  if vim.api.nvim_get_mode().mode:sub(1, 1) ~= "i" then
    return 0 -- gq, Replace mode: nothing to do
  end
  local buf = vim.api.nvim_get_current_buf()
  local l, c = unpack(vim.api.nvim_win_get_cursor(0))
  local el = M.element(buf, l)
  local w = (el == "paren" and M.is_fountain(buf)) and 0 or EL[el].wrap
  if w == 0 then
    return 0
  end
  local line = vim.api.nvim_get_current_line()
  local before, after = line:sub(1, c), line:sub(c + 1)
  if vim.fn.strdisplaywidth(before) + vim.fn.strdisplaywidth(vim.v.char) <= w then
    return 0
  end
  local indent, cut = #before:match("^ *"), nil
  for p in before:gmatch("() ") do -- the last blank before the cursor
    if p > indent + 1 then
      cut = p
    end
  end
  if not cut then
    return 0 -- one word wider than the element: it runs on
  end
  -- the word being typed goes down to the next line, at the same stop; a
  -- parenthetical hangs one column in, inside its "("
  local moved = before:sub(cut):gsub("^ +", "")
  local hang = el == "paren" and string.rep(" ", EL.paren.indent + 1) or before:match("^ *")
  vim.api.nvim_buf_set_lines(buf, l - 1, l, false, { rstrip(before:sub(1, cut - 1)), hang .. moved .. after })
  vim.api.nvim_win_set_cursor(0, { l + 1, #hang + #moved })
  return 0
end

-- ------------------------------------------------------------ page breaks
-- Print only: the buffer stays as typed. Rows arrive with what each one is
-- (meta[i] = { el = element, line = buffer line }); pages leave with studio
-- breaks:
--   - a character name (and any parenthetical under it) never ends a page
--     without its dialogue: the speech moves to the next page;
--   - a scene heading never ends a page without its first action line;
--   - dialogue that crosses a page ends with (MORE) at the character stop and
--     resumes under NAME (CONT'D), preferring a break after a full sentence.
-- A page after the first never opens on a blank row.
local MORE = string.rep(" ", EL.character.indent) .. "(MORE)"

local function first_row_of_line(meta, i)
  while i > 1 and meta[i - 1].line == meta[i].line do
    i = i - 1
  end
  return i
end

local function speeches(rows, meta)
  -- speech[i] = first row of the character line whose speech row i is in
  -- (a long name can wrap onto two rows: both belong to it)
  local speech, cur = {}, nil
  for i, r in ipairs(rows) do
    if vim.trim(r) == "" then
      cur = nil
    elseif meta[i].el == "character" then
      cur = first_row_of_line(meta, i)
      speech[i] = cur
    elseif cur and (meta[i].el == "dialogue" or meta[i].el == "paren") then
      speech[i] = cur
    else
      cur = nil
    end
  end
  return speech
end

local function sentence_end(r)
  return rstrip(r):match("[%.!?][\"')]*$") ~= nil or rstrip(r):match("%-%-$") ~= nil
end

-- NAME (CONT'D) for the speech whose name starts at row sp: every row of the
-- name, any extension kept, an existing (CONT'D) in any case not doubled.
local function contd(rows, meta, sp)
  local parts, k = {}, sp
  while rows[k] and meta[k].line == meta[sp].line do
    parts[#parts + 1] = vim.trim(rows[k])
    k = k + 1
  end
  local name = table.concat(parts, " "):gsub("%s*%([Cc][Oo][Nn][Tt]'[Dd]%)$", "")
  return string.rep(" ", EL.character.indent) .. name .. " (CONT'D)"
end

function M.paginate(rows, meta, rpp)
  local speech = speeches(rows, meta)
  local pages, i, carry = {}, 1, nil
  while i <= #rows do
    local page = {}
    if carry then
      page[1], carry = carry, nil
    elseif #pages > 0 then
      while i <= #rows and vim.trim(rows[i]) == "" do
        i = i + 1
      end
      if i > #rows then
        break
      end
    end
    local b = math.min(#rows + 1, i + rpp - #page) -- rows i .. b-1 fit
    local more = false
    -- Each move takes the break strictly earlier and never to row i or before,
    -- so this settles in at most a page's worth of steps.
    while b <= #rows and b > i + 1 do
      local p = b - 1 -- last row with text on the page
      while p >= i and vim.trim(rows[p]) == "" do
        p = p - 1
      end
      if p < i then
        break
      end
      local sp = speech[p]
      local nb -- the earlier break a rule asks for, if any
      if meta[p].el == "scene" then
        nb = first_row_of_line(meta, p) -- a heading never ends a page
      elseif sp and p == b - 1 and speech[b] == sp then
        -- the speech crosses the page: (MORE) needs a row, and must follow
        -- dialogue of this speech; prefer the end of a sentence
        local k, plain = nil, nil
        for j = b - 1, i + 1, -1 do
          if speech[j - 1] == sp and meta[j - 1].el == "dialogue" then
            plain = plain or j
            if sentence_end(rows[j - 1]) then
              k = j
              break
            end
          end
        end
        k = k or plain
        if k then
          b, more = k, true
          carry = contd(rows, meta, sp)
          break
        end
        nb = sp -- no dialogue of it fits here: the whole speech goes over
      elseif sp and (meta[p].el == "character" or meta[p].el == "paren") then
        nb = sp -- a name or parenthetical never ends a page without its dialogue
      end
      if not nb or nb <= i or nb >= b then
        break
      end
      b = nb
    end
    for k = i, b - 1 do
      page[#page + 1] = rows[k]
    end
    if more then
      page[#page + 1] = MORE
    end
    pages[#pages + 1] = page
    i = b
  end
  if #pages == 0 then
    pages[1] = {}
  end
  return pages
end

function M.is_attached(buf)
  return attached[bufnr(buf)] ~= nil
end

local SAVED = { "textwidth", "formatexpr", "autoindent", "formatoptions", "expandtab", "shiftwidth", "softtabstop",
  "smartindent", "cindent", "indentexpr", "indentkeys" }

function M.attach(buf)
  buf = bufnr(buf)
  if attached[buf] then
    return
  end
  local bo = vim.bo[buf]
  local saved = {}
  for _, o in ipairs(SAVED) do
    saved[o] = bo[o]
  end
  attached[buf] = saved
  bo.autoindent = true
  bo.expandtab = true
  bo.shiftwidth = 1 -- <C-t>/<C-d> move one column: how Enter places a transition
  bo.softtabstop = 0
  bo.smartindent = false
  bo.cindent = false
  bo.indentexpr = "v:lua.require'platen.screenplay'.indent(v:lnum)"
  bo.indentkeys = "o,O"
  bo.formatoptions = "t" -- auto-wrap; no 'l', so long lines wrap too
  bo.textwidth = 1 -- every character past column 1 asks formatexpr (M.format)
  bo.formatexpr = "v:lua.require'platen.screenplay'.format()"
  local map = function(lhs, fn, desc)
    vim.keymap.set("i", lhs, fn, { buffer = buf, expr = true, desc = "platen screenplay: " .. desc })
  end
  map("<CR>", M.enter, "end the element, go to the next")
  map("<Tab>", function() return M.tab(1) end, "next element / parenthetical")
  map("<S-Tab>", function() return M.tab(-1) end, "previous element")
  local group = vim.api.nvim_create_augroup("platen.screenplay." .. buf, { clear = true })
  vim.api.nvim_create_autocmd("InsertCharPre", {
    group = group, buffer = buf,
    callback = function()
      local l = vim.api.nvim_win_get_cursor(0)[1]
      if pending[buf] then -- first key on the line Enter opened
        if vim.trim(vim.api.nvim_get_current_line()) == "" then
          choose(buf, l, pending[buf])
        end
        pending[buf] = nil
      end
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
      pending[buf] = nil
      local l = vim.api.nvim_win_get_cursor(0)[1]
      local el = M.element(buf, l)
      local line = vim.api.nvim_get_current_line()
      if line ~= "" and vim.trim(line) == "" then
        vim.api.nvim_buf_set_lines(buf, l - 1, l, false, { "" }) -- a line of spaces is not blank to Fountain
      else
        local fixed = EL[el].upper and line:upper() or line -- pasted text skips InsertCharPre
        if el == "transition" then
          -- Esc ends the line as Enter would: flush right. A script's last
          -- line (FADE OUT.) is left this way, never with Enter.
          local text = vim.trim(fixed)
          fixed = string.rep(" ", math.max(40, TW - vim.fn.strdisplaywidth(text))) .. text
        end
        if fixed ~= line then
          vim.api.nvim_buf_set_lines(buf, l - 1, l, false, { fixed })
        end
      end
    end,
  })
  -- A buffer unloaded or reused by :edit loses its maps and options: forget it.
  vim.api.nvim_create_autocmd({ "BufUnload", "BufDelete", "BufWipeout" }, {
    group = group, buffer = buf, callback = function()
      attached[buf], picks[buf], pending[buf] = nil, nil, nil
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
  attached[buf], picks[buf], pending[buf] = nil, nil, nil
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
  pcall(vim.api.nvim_del_augroup_by_id, saved.group)
  for _, lhs in ipairs({ "<CR>", "<Tab>", "<S-Tab>" }) do
    pcall(vim.keymap.del, "i", lhs, { buffer = buf })
  end
  if vim.api.nvim_buf_is_valid(buf) then
    for _, o in ipairs(SAVED) do
      vim.bo[buf][o] = saved[o]
    end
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
