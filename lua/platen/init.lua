-- platen.nvim — a typewriter for Neovim, on a letter-size page.
--
-- Geometry is pica: 10 characters per inch, 6 lines per inch. A US letter
-- sheet (8.5 x 11 in) is therefore 85 columns x 66 rows, and one screen cell
-- is one character position on paper. With 1-inch margins the text block is
-- 65 x 54. Print (:PlatenPrint) uses Courier 12pt, which is exactly 10 cpi,
-- and takes its line breaks from Neovim's own soft wrap, so the printed page
-- matches the screen row for row, at the same line spacing.
--
-- Screen, top to bottom:
--   desk         blank surround
--   sheet        rows already typed on the current page, at the line spacing
--   strike line  a one-row editing window: the only live row, as on a typewriter
--   scale        pica ruler that moves with the paper; fixed pointer at strike
--   machine      body of the typewriter, with a page/line/column readout
--
-- Horizontally the strike column is fixed and the sheet slides left under it
-- as you type. A soft wrap at the right margin is the carriage return.

local M = {}

local PRESETS = {
  -- margins in pica columns (left, right) and rows (top, bottom)
  letter = { left = 10, right = 10, top = 6, bottom = 6 }, -- 1" all round: 65 x 54
  screenplay = { left = 15, right = 10, top = 6, bottom = 5 }, -- 1.5" binding edge: 60 x 55
  wide = { left = 6, right = 6, top = 3, bottom = 3 }, -- 0.6" sides, 0.5" top/bottom: 73 x 60
}
M.presets = PRESETS

M.config = {
  sheet = { width = 85, height = 66 }, -- US letter at pica (10 cpi, 6 lpi)
  margins = "letter", -- preset name or { left, right, top, bottom }
  spacing = 1, -- line spacing lever: 1, 1.5, 2, 2.5, 3
  strike = 0.5, -- strike column: fraction of screen width, or an integer column
  gutter = 4, -- desk columns the sheet never covers, each side (less on a narrow screen)
  platen_row = 0.62, -- strike line: fraction of screen height
  screen_rows = true, -- j/k move by wrapped row while active
  paging = true, -- scroll keys and the wheel roll the paper by rows while active
  fountain = true, -- rolling in a .fountain buffer sets screenplay margins and mode
}

local state = nil

-- ---------------------------------------------------------------- geometry

local function margins()
  local m = M.config.margins
  if type(m) == "string" then
    m = PRESETS[m] or PRESETS.letter
  end
  return m
end

local function geometry()
  local m = margins()
  local SW, SH = M.config.sheet.width, M.config.sheet.height
  local sp = M.config.spacing
  local g = {
    W = vim.o.columns,
    H = vim.o.lines - vim.o.cmdheight, -- floats cover the statusline row too
    SW = SW,
    L = m.left,
    top = m.top,
    sp = sp,
    TW = SW - m.left - m.right, -- text width (columns)
    TH = SH - m.top - m.bottom, -- single-spaced lines in the text block
  }
  -- Typed rows per page: row j sits at line floor(j * sp) of the text block.
  g.RPP = math.floor((g.TH - 1) / sp) + 1
  g.R = math.max(1, math.min(g.H - 3, math.floor(g.H * M.config.platen_row)))
  local s = M.config.strike
  local want = s < 1 and math.floor(g.W * s) or s
  -- Carriage travel is bounded: the sheet can't leave the screen, and it stops
  -- G columns short of either edge, so there is desk on both sides of the
  -- paper wherever it is. A screen with less than 2G to spare shares what it
  -- has. Holding the strike column for a whole row needs S in
  -- [G + L + TW - 1, W - SW - G + L].
  g.G = math.max(0, math.min(tonumber(M.config.gutter) or 0, math.floor((g.W - g.SW) / 2)))
  local lo, hi = g.G + g.L + g.TW - 1, math.max(g.L, g.W - g.SW - g.G + g.L)
  g.S = (lo <= hi) and math.max(lo, math.min(want, hi)) or hi
  return g
end

-- Page number, studio screenplay style: "2." from page 2 on, none on page 1,
-- ending on the right margin, half an inch (3 rows) from the top edge. Only on
-- the screenplay margins; letter and wide sheets carry no number. It is an
-- output step: M.pdf adds it to each printed page, and it is never written
-- into the buffer or the file. `page` is 1-based. Returns the label and the
-- sheet column where it starts, or nil.
local NUMBER_ROW = 3
local function page_number(page)
  if M.config.margins ~= "screenplay" or page < 2 then
    return nil
  end
  local label = page .. "."
  return label, M.config.sheet.width - margins().right - #label
end

-- Line offset (in single-spaced screen rows) of typed row j on its page.
local function line_of(j, sp)
  return math.floor(j * sp + 1e-9)
end

-- ------------------------------------------------------------- highlights

local function highlights()
  local set = function(name, val)
    val.default = true
    vim.api.nvim_set_hl(0, name, val)
  end
  set("PlatenDesk", { bg = "#1c1a18" })
  set("PlatenPaper", { fg = "#1f1d1a", bg = "#f3eee2" })
  set("PlatenScale", { fg = "#cfc9bb", bg = "#2b2926" })
  set("PlatenScaleMajor", { fg = "#f3eee2", bg = "#2b2926", bold = true })
  set("PlatenStop", { fg = "#c8553d", bg = "#2b2926", bold = true })
  set("PlatenPointer", { fg = "#1f1d1a", bg = "#d9b44a", bold = true })
  set("PlatenMachine", { fg = "#8f897c", bg = "#3a3733" })
  set("PlatenElement", { fg = "#d9b44a", bg = "#3a3733", bold = true })
  set("PlatenVisual", { link = "Visual" })
end

-- ---------------------------------------------------------------- windows

-- A click goes to whatever window is under the pointer. Every platen layer but
-- the one-row page refuses focus, so a click on the desk, scale or sheet lands
-- on the hidden origin window, and entering a normal window means "leave". The
-- page is buffer-local, so swallow the clicks there while the carriage is up.
local MOUSE = { "<LeftMouse>", "<2-LeftMouse>", "<3-LeftMouse>", "<4-LeftMouse>", "<LeftDrag>",
  "<LeftRelease>", "<RightMouse>", "<RightDrag>", "<RightRelease>", "<MiddleMouse>" }
local MOUSE_MODES = { "n", "i", "x", "s" }

-- Paging. The live window is one row tall, so Neovim's own scroll keys all
-- come out as "one line". Here they roll the paper instead, in wrapped rows:
-- a row, half of the sheet that shows above the strike line, a whole page
-- (the same row of the next sheet), or three rows for a notch of the wheel.
-- Each is a cursor move, so the carriage follows and a count multiplies it.
local function half()
  local g = geometry()
  return math.max(1, math.floor(g.R / g.sp / 2))
end
local function sheet()
  return geometry().RPP
end
local PAGING = {
  { { "n", "x" }, "<C-e>", 1 }, { { "n", "x" }, "<C-y>", -1 },
  { { "n", "x" }, "<C-d>", half, 1 }, { { "n", "x" }, "<C-u>", half, -1 },
  { { "n", "x" }, "<C-f>", sheet, 1 }, { { "n", "x" }, "<C-b>", sheet, -1 },
  { { "n", "x", "i" }, "<PageDown>", sheet, 1 }, { { "n", "x", "i" }, "<PageUp>", sheet, -1 },
  { { "n", "x", "i" }, "<ScrollWheelDown>", 3 }, { { "n", "x", "i" }, "<ScrollWheelUp>", -3 },
}
local function roll(rows, sign)
  return function()
    local n = (type(rows) == "function" and rows() * sign or rows) * vim.v.count1
    pcall(vim.cmd, ("normal! %d%s"):format(math.abs(n), n > 0 and "gj" or "gk"))
  end
end

local function float(buf, cfg, enter)
  cfg = vim.tbl_extend("force", {
    relative = "editor",
    style = "minimal",
    border = "none",
    focusable = false,
  }, cfg)
  return vim.api.nvim_open_win(buf, enter or false, cfg)
end

local function scratch()
  local b = vim.api.nvim_create_buf(false, true)
  vim.bo[b].bufhidden = "wipe"
  return b
end

local function place(win, row, col, width, height)
  vim.api.nvim_win_set_config(win, {
    relative = "editor",
    row = row,
    col = col,
    width = math.max(1, width),
    height = math.max(1, height),
  })
end

local function wrap_options(win)
  local wo = vim.wo[win]
  wo.wrap = true -- soft wrap at the right margin; wrapping is the carriage return
  wo.linebreak = true -- break at word boundaries
  wo.breakindent = false
  wo.showbreak = ""
  wo.list = false
end

-- ------------------------------------------------------------ measurement

-- Screen rows of buffer line l (1-based) in win, through display column
-- vcol_end (exclusive), or the whole line when nil.
local function rows_of(win, l, vcol_end)
  local opts = { start_row = l - 1, end_row = l - 1 }
  if vcol_end then
    opts.start_vcol, opts.end_vcol = 0, vcol_end
  end
  return vim.api.nvim_win_text_height(win, opts).all
end

-- Wrapped rows of line l exactly as win displays them: a list of strings.
-- Each row boundary is found by binary search over the line's characters,
-- asking Neovim how many rows the prefix through that character occupies.
local function line_rows(win, l, text)
  if text == "" then
    return { "" }, { { 1, 0 } }
  end
  local h = rows_of(win, l)
  local starts = { 1 }
  if h > 1 then
    local pos = vim.str_utf_pos(text)
    local function height_through(i)
      local vc = vim.fn.virtcol({ l, pos[i] }, 1, win)[1] - 1
      return rows_of(win, l, vc + 1)
    end
    local lo = 1
    for k = 2, h do
      -- first character index whose prefix spans k rows
      local a, b = lo, #pos
      while a < b do
        local mid = math.floor((a + b) / 2)
        if height_through(mid) >= k then
          b = mid
        else
          a = mid + 1
        end
      end
      table.insert(starts, pos[a])
      lo = a
    end
  end
  local rows, spans = {}, {}
  for i, s in ipairs(starts) do
    local e = starts[i + 1] and (starts[i + 1] - 1) or #text
    rows[i] = (text:sub(s, e):gsub("%s+$", ""):gsub("\t", "    "))
    spans[i] = { s, e } -- the row's bytes of the line, first and last
  end
  return rows, spans
end

-- Cursor position in document rows: zero-based row from the top of the
-- document, and the cursor's row index within its own line.
local function cursor_rows(win)
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local above = 0
  if lnum > 1 then
    above = vim.api.nvim_win_text_height(win, { start_row = 0, end_row = lnum - 2 }).all
  end
  local vc = vim.api.nvim_win_call(win, function()
    return vim.fn.virtcol(".") - 1
  end)
  local within = rows_of(win, lnum, vc + 1) - 1
  -- A character typed into the last column leaves the insert cursor past the
  -- end of a full row, and Neovim draws it at the start of the next row, which
  -- has no text yet, so the text height above does not count that row. The
  -- cursor's display column does: it counts every cell, wrap filler included.
  local pushed = math.floor(vc / vim.api.nvim_win_get_width(win))
  if pushed > within then
    return above + pushed, pushed, lnum, true
  end
  return above + within, within, lnum, false
end

-- The `n` rows immediately above the cursor's row, nearest last. The second
-- list says where each row comes from: its line, that line's text, and the
-- row's first and last byte of it.
local function rows_above(win, n, within, lnum)
  local out, from = {}, {}
  local buf = vim.api.nvim_win_get_buf(win)
  local l = lnum
  local text = vim.api.nvim_buf_get_lines(buf, l - 1, l, false)[1]
  local rows, spans = line_rows(win, l, text)
  local idx = within -- rows[1..within] are above the cursor in its own line
  while #out < n do
    if idx >= 1 and rows[idx] then
      table.insert(out, 1, rows[idx])
      table.insert(from, 1, { l = l, text = text, s = spans[idx][1], e = spans[idx][2] })
      idx = idx - 1
    elseif idx >= 1 then
      idx = idx - 1 -- the empty row a full last row pushes the cursor onto
    else
      l = l - 1
      if l < 1 then
        break
      end
      text = vim.api.nvim_buf_get_lines(buf, l - 1, l, false)[1]
      rows, spans = line_rows(win, l, text)
      idx = #rows
    end
  end
  return out, from
end

-- The Visual selection, as a function from a line and its text to the first
-- and last selected byte of that line (nil when none of it is selected). Only
-- the strike line is a real window, so Neovim highlights a selection there
-- and nowhere else; the carriage paints the same thing onto the sheet.
local KIND = { v = "v", V = "V", ["\22"] = "b", s = "v", S = "V", ["\19"] = "b" }
local function selection(win)
  local kind = KIND[vim.fn.mode()]
  if not kind or vim.api.nvim_get_current_win() ~= win then
    return nil
  end
  local p, q = vim.fn.getpos("v"), vim.fn.getpos(".")
  local l1, c1, l2, c2 = p[2], p[3], q[2], q[3]
  if l1 > l2 or (l1 == l2 and c1 > c2) then
    l1, c1, l2, c2 = l2, c2, l1, c1
  end
  local function char_end(text, c) -- last byte of the character that starts at byte c
    c = math.max(1, math.min(c, #text))
    return c + vim.str_utf_end(text, c)
  end
  local left, right
  if kind == "b" then
    local a, b = vim.fn.virtcol("v", 1), vim.fn.virtcol(".", 1)
    left, right = math.min(a[1], b[1]), math.max(a[2], b[2])
    if vim.fn.winsaveview().curswant >= vim.v.maxcol then
      right = vim.v.maxcol -- "$": to the end of every line
    end
  end
  return function(l, text)
    if l < l1 or l > l2 then
      return nil
    elseif kind == "V" or (kind == "v" and text == "") then
      return 1, #text
    elseif kind == "v" then
      return (l == l1) and c1 or 1, (l == l2) and char_end(text, c2) or #text
    end
    if vim.fn.virtcol({ l, "$" }) - 1 < left then
      return nil -- the line ends before the block starts
    end
    local a = vim.fn.virtcol2col(win, l, left)
    local b = right >= vim.v.maxcol and #text or char_end(text, vim.fn.virtcol2col(win, l, right))
    return a, b
  end
end

-- ------------------------------------------------------------------- scale

local function draw_scale(g, sheet_col)
  local cells, hls = {}, {}
  local stop_l, stop_r = g.L, g.L + g.TW
  for x = 0, g.W - 1 do
    cells[x + 1] = " "
  end
  for x = 0, g.W - 1 do
    local s = x - sheet_col
    if s >= 0 and s <= g.SW then
      if s % 10 == 0 then
        local label = tostring(s)
        for i = 1, #label do
          if x + i <= g.W then
            cells[x + i] = label:sub(i, i)
            table.insert(hls, { x + i - 1, "PlatenScaleMajor" })
          end
        end
      elseif cells[x + 1] == " " then
        cells[x + 1] = (s % 5 == 0) and "|" or "'"
      end
      if s == stop_l or s == stop_r then
        -- margin stop: a red ▾ on a tick, or a red numeral if a label sits there
        if s % 10 ~= 0 then
          cells[x + 1] = "▾"
        end
        table.insert(hls, { x, "PlatenStop" })
      end
    end
  end
  local buf = vim.api.nvim_win_get_buf(state.scale)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { table.concat(cells) })
  vim.api.nvim_buf_clear_namespace(buf, state.ns, 0, -1)
  local byte_of = function(x) -- cells may be multibyte (▾)
    return #table.concat(cells, "", 1, x)
  end
  for _, h in ipairs(hls) do
    local b0 = byte_of(h[1])
    vim.api.nvim_buf_set_extmark(buf, state.ns, 0, b0, { end_col = b0 + #cells[h[1] + 1], hl_group = h[2] })
  end
  local p0 = byte_of(g.S)
  vim.api.nvim_buf_set_extmark(buf, state.ns, 0, p0,
    { end_col = p0 + #cells[g.S + 1], hl_group = "PlatenPointer", priority = 200 })
end

-- The element the cursor's line is, named as a script names it, in screenplay
-- mode only. The indent is the element (doc/screenplay.md), so Tab cycling an
-- empty line shows each element's name as the line moves to its stop.
local ELEMENT_NAME = {
  scene = "SCENE HEADING", action = "ACTION", shot = "SHOT", character = "CHARACTER",
  paren = "PARENTHETICAL", dialogue = "DIALOGUE", transition = "TRANSITION",
}
M.element_names = ELEMENT_NAME

local function element_at(buf, lnum)
  local sp = require("platen.screenplay")
  if not sp.is_attached(buf) then
    return nil
  end
  return ELEMENT_NAME[sp.element(buf, lnum)]
end

local function draw_machine(g, page, rp, c, lnum)
  local buf = vim.api.nvim_win_get_buf(state.machine)
  local m = margins()
  local info = string.format("page %d    line %d of %d    col %d of %d    spacing %s    margins %d / %d",
    page + 1, rp + 1, g.RPP, c + 1, g.TW, tostring(g.sp), m.left, m.right)
  local label = element_at(state.buf, lnum)
  local text = label and (label .. "    " .. info) or info
  local pad = math.max(0, math.floor((g.W - vim.fn.strdisplaywidth(text)) / 2))
  -- The readout is the first row of the machine that always shows (the body
  -- is a single row on a short screen), so the element name leads it.
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "", string.rep(" ", pad) .. text })
  vim.api.nvim_buf_clear_namespace(buf, state.ns, 0, -1)
  if label then
    vim.api.nvim_buf_set_extmark(buf, state.ns, 1, pad, { end_col = pad + #label, hl_group = "PlatenElement" })
  end
end

-- ---------------------------------------------------------------- carriage

local function carriage()
  if not state or not vim.api.nvim_win_is_valid(state.page) then
    return
  end
  local g = geometry()
  local win = state.page

  -- The strike line: a one-row window. Size it first so wrapping is current.
  place(win, g.R, 0, g.TW, 1)

  -- Vertical: which page, and which typed row of it, the cursor is on.
  local dr, within, lnum, pushed = cursor_rows(win)
  -- Pushed past a full row, the cursor is on a row its line does not have, and
  -- Neovim draws the next line of the buffer there. Nothing has been typed on
  -- that row yet, so it shows as paper: one row of blanks laid over the start
  -- of the next line, for as long as the cursor is there.
  local pbuf = vim.api.nvim_win_get_buf(win)
  vim.api.nvim_buf_clear_namespace(pbuf, state.ns, 0, -1)
  if pushed and lnum < vim.api.nvim_buf_line_count(pbuf) then
    vim.api.nvim_buf_set_extmark(pbuf, state.ns, lnum, 0, {
      virt_text = { { string.rep(" ", g.TW), "PlatenPaper" } }, virt_text_pos = "overlay", hl_mode = "replace",
    })
  end
  local page, rp = math.floor(dr / g.RPP), dr % g.RPP

  -- Horizontal: cursor column within its wrapped row (wincol validates it).
  local c = vim.api.nvim_win_call(win, function()
    return vim.fn.wincol() - 1
  end)
  local sheet_col = math.max(g.G, math.min(g.S - g.L - c, math.max(g.G, g.W - g.SW - g.G)))

  -- The sheet: rows already typed on this page, placed at the line spacing,
  -- counted back from the strike line. Its top edge is the page's top margin.
  local cur_line = line_of(rp, g.sp)
  local sheet_top = math.max(0, g.R - cur_line - g.top)
  local visible = {} -- typed rows of this page that land on screen
  for j = rp - 1, 0, -1 do
    if g.R - (cur_line - line_of(j, g.sp)) < 0 then
      break
    end
    table.insert(visible, 1, j)
  end
  local above, from = rows_above(win, #visible, within, lnum)
  local selected = selection(win)
  local marks = {} -- selected stretches of the sheet: row, first column, end column
  -- The page window starts at the top of the cursor's paragraph so Neovim
  -- never scrolls part of a line (which would paint "<<<" over the text). Its
  -- rows above the strike line are hidden under the sheet, which sits on top
  -- and shows those rows at the line spacing instead.
  local ptop = math.max(0, g.R - within)
  local cover_top = math.min(sheet_top, ptop)

  local pad = string.rep(" ", g.L)
  local lines = {}
  for _ = cover_top, g.R - 1 do
    lines[#lines + 1] = ""
  end
  for i, j in ipairs(visible) do
    local y = g.R - (cur_line - line_of(j, g.sp))
    local text = above[i - (#visible - #above)]
    if text and y >= sheet_top and y < g.R then
      lines[y - cover_top + 1] = pad .. text
      local f = from[i - (#visible - #above)]
      local a, b
      if selected then
        a, b = selected(f.l, f.text)
      end
      if a and f.text == "" then
        marks[#marks + 1] = { y - cover_top, g.L } -- an empty line shows as one cell, as in Neovim
      elseif a then
        local lo, hi = math.max(a, f.s), math.min(b, f.e)
        local function col(upto) -- sheet column after the row's bytes through `upto`
          return math.min(#text, #(f.text:sub(f.s, upto):gsub("\t", "    ")))
        end
        if lo <= hi and col(hi) > col(lo - 1) then
          marks[#marks + 1] = { y - cover_top, g.L + col(lo - 1), g.L + col(hi) }
        end
      end
    end
  end
  local sbuf = vim.api.nvim_win_get_buf(state.sheet)
  vim.api.nvim_buf_set_lines(sbuf, 0, -1, false, #lines > 0 and lines or { "" })
  vim.api.nvim_buf_clear_namespace(sbuf, state.ns, 0, -1)
  for y = cover_top, sheet_top - 1 do -- above this sheet's top edge: desk
    vim.api.nvim_buf_set_extmark(sbuf, state.ns, y - cover_top, 0, { line_hl_group = "PlatenDesk" })
  end
  for _, m in ipairs(marks) do
    if m[3] then
      vim.api.nvim_buf_set_extmark(sbuf, state.ns, m[1], m[2], { end_col = m[3], hl_group = "PlatenVisual" })
    else
      vim.api.nvim_buf_set_extmark(sbuf, state.ns, m[1], 0,
        { virt_text = { { " ", "PlatenVisual" } }, virt_text_win_col = m[2] })
    end
  end

  place(state.desk, 0, 0, g.W, g.H)
  place(win, ptop, sheet_col + g.L, g.TW, g.R - ptop + 1)
  place(state.strip, g.R, sheet_col, g.SW, 1)
  if g.R > cover_top then
    place(state.sheet, cover_top, sheet_col, g.SW, g.R - cover_top)
    vim.api.nvim_win_set_config(state.sheet, { hide = false })
  else
    vim.api.nvim_win_set_config(state.sheet, { hide = true })
  end
  place(state.scale, g.R + 1, 0, g.W, 1)
  place(state.machine, g.R + 2, 0, g.W, g.H - g.R - 2)

  -- Cursor on the strike line: the page window's bottom row.
  vim.api.nvim_win_call(win, function()
    local height = vim.api.nvim_win_get_height(win)
    -- normal! cannot leave the cursor past the last character, where it sits
    -- while typing at the end of a line: it comes back one column short, and
    -- the next key lands before the last one typed. So the scroll puts the
    -- cursor back, with the column it remembers for j and k. (Neovim 0.13
    -- keeps the one-row window's skipcol when it grows, so the scroll runs at
    -- every wrap; before that it rarely ran while typing.)
    local was = vim.fn.winsaveview()
    -- The window starts at the top of the cursor's paragraph, or as many rows
    -- into it as do not fit above the strike line. Say so outright: resizing
    -- the window twice a key can leave Neovim 0.13 with the scroll of one line
    -- applied to the line above, and winline() below then reports the cursor
    -- on the bottom row while the row painted there is the one before it.
    local skip = math.max(0, within - (height - 1)) * vim.api.nvim_win_get_width(win)
    if was.topline ~= lnum or was.skipcol ~= skip then
      vim.fn.winrestview({ topline = lnum, skipcol = skip })
    end
    for _ = 1, 4 do
      local delta = vim.fn.winline() - height
      if delta == 0 then
        break
      end
      vim.cmd("noautocmd normal! " .. math.abs(delta) .. (delta > 0 and "\5" or "\25")) -- <C-e> / <C-y>
      local now = vim.fn.winsaveview()
      if now.col ~= was.col or now.coladd ~= was.coladd or now.curswant ~= was.curswant then
        vim.fn.winrestview({ lnum = was.lnum, col = was.col, coladd = was.coladd, curswant = was.curswant })
      end
    end
  end)

  draw_scale(g, sheet_col)
  draw_machine(g, page, rp, c, lnum)
end

-- ---------------------------------------------------------------- lifecycle

local function page_options(win)
  wrap_options(win)
  local wo = vim.wo[win]
  wo.smoothscroll = true -- one-row window shows the cursor's row of a wrapped line
  wo.scrolloff = 0
  wo.sidescrolloff = 0
  wo.number = false
  wo.relativenumber = false
  wo.signcolumn = "no"
  wo.foldcolumn = "0"
  wo.cursorline = false
  wo.winhighlight = "NormalFloat:PlatenPaper,Normal:PlatenPaper,EndOfBuffer:PlatenPaper,Visual:PlatenVisual"
  wo.fillchars = "eob: ,lastline: " -- no "@@@" where the next line does not fit
end

function M.enable()
  if state then
    return
  end
  local g = geometry()
  if g.W < g.SW then
    vim.notify(("platen: screen is %d columns; a letter sheet needs %d"):format(g.W, g.SW), vim.log.levels.WARN)
  end
  highlights()
  local origin = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local fountain -- what rolling in a .fountain buffer changed, undone on roll-out
  if M.config.fountain and (vim.bo[buf].filetype == "fountain" or vim.api.nvim_buf_get_name(buf):match("%.fountain$")) then
    fountain = { margins = M.config.margins, attached = not require("platen.screenplay").is_attached(buf) }
    M.config.margins = "screenplay"
    require("platen.screenplay").attach(buf)
    g = geometry()
  end
  local cursor = vim.api.nvim_win_get_cursor(origin)
  state = { origin = origin, buf = buf, ns = vim.api.nvim_create_namespace("platen"), fountain = fountain }

  state.desk = float(scratch(), { row = 0, col = 0, width = g.W, height = g.H, zindex = 40 })
  state.strip = float(scratch(), { row = g.R, col = 0, width = g.SW, height = 1, zindex = 45 }) -- paper behind the strike line
  state.sheet = float(scratch(), { row = 0, col = 0, width = g.SW, height = 1, zindex = 52 }) -- typed rows, over the page window
  state.scale = float(scratch(), { row = g.R + 1, col = 0, width = g.W, height = 1, zindex = 60 })
  state.machine = float(scratch(), { row = g.R + 2, col = 0, width = g.W, height = 1, zindex = 55 })
  state.page = float(buf, { row = g.R, col = 0, width = g.TW, height = 1, zindex = 50, focusable = true }, true)
  vim.wo[state.desk].winhighlight = "NormalFloat:PlatenDesk"
  vim.wo[state.sheet].winhighlight = "NormalFloat:PlatenPaper"
  vim.wo[state.strip].winhighlight = "NormalFloat:PlatenPaper"
  vim.wo[state.scale].winhighlight = "NormalFloat:PlatenScale"
  vim.wo[state.machine].winhighlight = "NormalFloat:PlatenMachine"
  page_options(state.page)
  vim.api.nvim_win_set_cursor(state.page, cursor)

  if M.config.screen_rows then
    for _, mode in ipairs({ "n", "x" }) do
      vim.keymap.set(mode, "j", "gj", { buffer = buf })
      vim.keymap.set(mode, "k", "gk", { buffer = buf })
    end
  end

  for _, key in ipairs(MOUSE) do
    vim.keymap.set(MOUSE_MODES, key, "<Nop>", { buffer = buf, desc = "platen: clicks keep the carriage" })
  end
  state.paging = M.config.paging
  if state.paging then
    for _, p in ipairs(PAGING) do
      vim.keymap.set(p[1], p[2], roll(p[3], p[4]), { buffer = buf, desc = "platen: roll the paper" })
    end
  end

  state.augroup = vim.api.nvim_create_augroup("platen", { clear = true })
  -- ModeChanged: v, V and Ctrl-v start a selection without moving the cursor
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "TextChanged", "TextChangedI", "InsertEnter",
    "InsertLeave", "ModeChanged" }, {
    group = state.augroup,
    callback = function()
      if state and vim.api.nvim_get_current_win() == state.page then
        carriage()
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", { group = state.augroup, callback = carriage })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = state.augroup,
    pattern = tostring(state.page),
    callback = function()
      vim.schedule(M.disable)
    end,
  })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = state.augroup,
    callback = function()
      local w = vim.api.nvim_get_current_win()
      if not state or w == state.page or vim.api.nvim_win_get_config(w).relative ~= "" then
        return
      end
      if w == state.origin then
        -- the origin sits under the desk and is never a real destination
        -- (a click that got past the mappings): back to the page
        vim.schedule(function()
          if state and vim.api.nvim_win_is_valid(state.page) then
            vim.api.nvim_set_current_win(state.page)
          end
        end)
      else
        vim.schedule(M.disable)
      end
    end,
  })

  carriage()
end

function M.disable()
  if not state then
    return
  end
  local s = state
  state = nil
  if s.fountain then -- a .fountain roll-in: put back the margins, and the mode if it set it
    M.config.margins = s.fountain.margins
    if s.fountain.attached then
      require("platen.screenplay").detach(s.buf)
    end
  end
  pcall(vim.api.nvim_del_augroup_by_id, s.augroup)
  pcall(vim.api.nvim_buf_clear_namespace, s.buf, s.ns, 0, -1) -- the blank row laid over a next line
  if M.config.screen_rows then
    for _, mode in ipairs({ "n", "x" }) do
      pcall(vim.keymap.del, mode, "j", { buffer = s.buf })
      pcall(vim.keymap.del, mode, "k", { buffer = s.buf })
    end
  end
  for _, key in ipairs(MOUSE) do
    pcall(vim.keymap.del, MOUSE_MODES, key, { buffer = s.buf })
  end
  if s.paging then
    for _, p in ipairs(PAGING) do
      pcall(vim.keymap.del, p[1], p[2], { buffer = s.buf })
    end
  end
  local cursor
  if vim.api.nvim_win_is_valid(s.page) then
    cursor = vim.api.nvim_win_get_cursor(s.page)
  end
  for _, w in ipairs({ s.page, s.machine, s.scale, s.sheet, s.strip, s.desk }) do
    if w and vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_win_close, w, true)
    end
  end
  if vim.api.nvim_win_is_valid(s.origin) then
    vim.api.nvim_set_current_win(s.origin)
    if cursor and vim.api.nvim_win_get_buf(s.origin) == s.buf then
      pcall(vim.api.nvim_win_set_cursor, s.origin, cursor)
    end
  end
end

function M.toggle()
  if state then
    M.disable()
  else
    M.enable()
  end
end

function M.is_enabled()
  return state ~= nil
end

function M._state()
  return state
end

function M._geometry()
  return geometry()
end

-- ---------------------------------------------------------- the levers

local SPACINGS = { 1, 1.5, 2, 2.5, 3 }
M.spacings = SPACINGS

-- Margin stops: a preset name, or left right [top bottom] in pica.
function M.set_margins(spec)
  local m
  if type(spec) == "string" and PRESETS[spec] then
    m = spec
  elseif type(spec) == "table" then
    local cur = margins()
    m = {
      left = spec.left or spec[1] or cur.left,
      right = spec.right or spec[2] or cur.right,
      top = spec.top or spec[3] or cur.top,
      bottom = spec.bottom or spec[4] or cur.bottom,
    }
    local SW, SH = M.config.sheet.width, M.config.sheet.height
    if m.left < 0 or m.right < 0 or m.left + m.right > SW - 10 or m.top + m.bottom > SH - 6 then
      vim.notify("platen: margins leave too little paper", vim.log.levels.ERROR)
      return false
    end
  else
    vim.notify("platen: margins take a preset (" .. table.concat(vim.tbl_keys(PRESETS), ", ")
      .. ") or LEFT RIGHT [TOP BOTTOM] in pica", vim.log.levels.ERROR)
    return false
  end
  M.config.margins = m
  carriage()
  return true
end

-- Line spacing lever: 1, 1.5, 2, 2.5, 3 (6 lpi steps of half a line).
function M.set_spacing(sp)
  sp = tonumber(sp)
  if not sp or not vim.tbl_contains(SPACINGS, sp) then
    vim.notify("platen: spacing is one of 1, 1.5, 2, 2.5, 3", vim.log.levels.ERROR)
    return false
  end
  M.config.spacing = sp
  carriage()
  return true
end

-- Screenplay mode on the current page: tab stops and element flow
-- (doc/screenplay.md). Turning it on sets the screenplay margins.
function M.screenplay(on)
  local sp = require("platen.screenplay")
  local buf = state and state.buf or vim.api.nvim_get_current_buf()
  if on == nil then
    on = not sp.is_attached(buf)
  end
  if on then
    if not sp.is_attached(buf) then
      M._margins_before_screenplay = M.config.margins
    end
    M.config.margins = "screenplay"
    sp.attach(buf)
  else
    sp.detach(buf)
    if M._margins_before_screenplay then
      M.config.margins, M._margins_before_screenplay = M._margins_before_screenplay, nil
    end
  end
  if state and state.fountain then
    state.fountain = nil -- the writer took over the mode; roll-out leaves it as set
  end
  carriage()
  vim.notify("platen: screenplay mode " .. (on and "on" or "off"))
  return on
end

-- ------------------------------------------------------------------- print

-- Lay the buffer out exactly as the strike line wraps it (a hidden window of
-- the text width, same wrap options). Returns pages of row strings.
function M.layout(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local g = geometry()
  local win = vim.api.nvim_open_win(buf, false, {
    relative = "editor", row = 0, col = 0, width = g.TW, height = 10, hide = true, style = "minimal",
  })
  wrap_options(win)
  local rows, meta = {}, {}
  local screenplay = M.config.margins == "screenplay"
  local sp = screenplay and require("platen.screenplay")
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  vim.api.nvim_win_call(win, function()
    for l, text in ipairs(lines) do
      local el = sp and sp.element(buf, l)
      for _, r in ipairs(line_rows(win, l, text)) do
        rows[#rows + 1] = r
        meta[#rows] = { el = el, line = l }
      end
    end
  end)
  vim.api.nvim_win_close(win, true)
  if screenplay then -- studio page breaks (doc/screenplay.md); the buffer is untouched
    return sp.paginate(rows, meta, g.RPP), g
  end
  local pages = {}
  for i, r in ipairs(rows) do
    local p = math.floor((i - 1) / g.RPP) + 1
    pages[p] = pages[p] or {}
    table.insert(pages[p], r)
  end
  if #pages == 0 then
    pages[1] = {}
  end
  return pages, g
end

-- UTF-8 row -> WinAnsi bytes for the standard Courier font.
local WINANSI = {
  [0x2014] = 0x97, [0x2013] = 0x96, [0x2018] = 0x91, [0x2019] = 0x92,
  [0x201C] = 0x93, [0x201D] = 0x94, [0x2026] = 0x85, [0x2022] = 0x95,
}
local function pdf_string(s)
  local out = {}
  for _, cp in ipairs(vim.fn.str2list(s)) do -- LuaJIT has no utf8 library
    local b = cp < 0x80 and cp or WINANSI[cp] or ((cp >= 0xA0 and cp <= 0xFF) and cp) or 0x3F
    if b == 0x28 or b == 0x29 or b == 0x5C then
      table.insert(out, "\\" .. string.char(b))
    elseif b >= 0x80 then
      table.insert(out, string.format("\\%03o", b))
    else
      table.insert(out, string.char(b))
    end
  end
  return "(" .. table.concat(out) .. ")"
end

-- Minimal PDF: US letter, Courier 12pt (7.2pt advance = 10 cpi), leading
-- 12pt x spacing (6 lpi single), text block at the pica margins.
function M.pdf(pages, g)
  g = g or geometry()
  local m = margins()
  local x0 = m.left * 7.2
  local y0 = 792 - m.top * 12 - 9 -- first baseline: top margin, then cap height
  local objs = {}
  local function add(s)
    table.insert(objs, s)
    return #objs
  end
  add("<< /Type /Catalog /Pages 2 0 R >>")
  add("PAGES") -- placeholder, filled below
  local font = add("<< /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >>")
  local kids = {}
  for pi, rows in ipairs(pages) do
    local body = { "BT", "/F1 12 Tf", string.format("%g TL", 12 * g.sp), string.format("%.2f %.2f Td", x0, y0) }
    for _, r in ipairs(rows) do
      table.insert(body, pdf_string(r) .. " Tj T*")
    end
    table.insert(body, "ET")
    local label, label_col = page_number(pi)
    if label then
      table.insert(body, string.format("BT /F1 12 Tf %.2f %.2f Td %s Tj ET",
        label_col * 7.2, 792 - NUMBER_ROW * 12 - 9, pdf_string(label)))
    end
    local stream = table.concat(body, "\n")
    local content = add(string.format("<< /Length %d >>\nstream\n%s\nendstream", #stream, stream))
    local page = add(string.format(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 %d 0 R >> >> /Contents %d 0 R >>",
      font, content))
    table.insert(kids, page .. " 0 R")
  end
  objs[2] = string.format("<< /Type /Pages /Kids [%s] /Count %d >>", table.concat(kids, " "), #kids)
  local out, offsets = { "%PDF-1.4\n%\226\227\207\211\n" }, {}
  local pos = #out[1]
  for i, o in ipairs(objs) do
    local chunk = string.format("%d 0 obj\n%s\nendobj\n", i, o)
    offsets[i] = pos
    table.insert(out, chunk)
    pos = pos + #chunk
  end
  local xref = { "xref", string.format("0 %d", #objs + 1), "0000000000 65535 f " }
  for _, off in ipairs(offsets) do
    table.insert(xref, string.format("%010d 00000 n ", off))
  end
  table.insert(out, table.concat(xref, "\n") .. "\n")
  table.insert(out, string.format("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n", #objs + 1, pos))
  return table.concat(out)
end

function M.print(path, open)
  local buf = state and state.buf or vim.api.nvim_get_current_buf()
  if not path or path == "" then
    local name = vim.api.nvim_buf_get_name(buf)
    path = (name ~= "" and vim.fn.fnamemodify(name, ":r") or "platen") .. ".pdf"
  end
  local pages, g = M.layout(buf)
  local f = assert(io.open(path, "wb"))
  f:write(M.pdf(pages, g))
  f:close()
  vim.notify(("platen: %d page(s) -> %s"):format(#pages, path))
  if open then
    vim.ui.open(path)
  end
  return path, pages
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
end

return M
