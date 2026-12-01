-- Letter-sheet carriage, real keystrokes over RPC, plus print fidelity.
--   nvim --headless -u NONE -l tests/paper_spec.lua
local root = vim.fn.getcwd()
local fails = 0
local function check(label, ok, detail)
  if not ok then fails = fails + 1 end
  io.stdout:write(("%s %s%s\n"):format(ok and "ok  " or "FAIL", label, (not ok and detail) and ("  (" .. detail .. ")") or ""))
end

local para = "Tell me, Muse, of the man of many ways, who was driven far journeys, after he had "
  .. "sacked Troy's sacred citadel. Many were they whose cities he saw, whose minds he learned of, "
  .. "many the pains he suffered in his spirit on the wide sea, struggling for his own life."

local function child(columns, lines)
  local chan = vim.fn.jobstart({ "nvim", "--embed", "--headless", "-n", "-u", "NONE", "--cmd", "set rtp^=" .. root }, { rpc = true })
  local function lua(code, ...) return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... }) end
  lua(("vim.o.columns, vim.o.lines = %d, %d; vim.cmd.runtime(\"plugin/platen.lua\")"):format(columns, lines))
  return chan, lua
end

local probe = [[
  local p = require("platen"); local s = p._state(); local g = p._geometry()
  local cfg = vim.api.nvim_win_get_config(s.page)
  local sh = vim.api.nvim_win_get_config(s.sheet)
  return { x = cfg.col + vim.fn.wincol() - 1, y = cfg.row + vim.fn.winline() - 1, S = g.S, R = g.R,
           sheet_x = sh.col, text_x = cfg.col, L = g.L,
           machine = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(s.machine), 1, 2, false)[1] }
]]

-- 1. Wide screen: strike point (column and row) holds on every key.
do
  local chan, lua = child(200, 40)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_input", "i")
  local held, total, bad = 0, 0, nil
  for ch in para:gmatch(".") do
    vim.rpcrequest(chan, "nvim_input", ch)
    vim.wait(8)
    local r = lua(probe)
    total = total + 1
    if r.x == r.S and r.y == r.R and r.text_x - r.sheet_x == r.L then held = held + 1
    elseif not bad then bad = ("key %d: x=%d y=%d want %d,%d"):format(total, r.x, r.y, r.S, r.R) end
  end
  local r = lua(probe)
  check(("200x40: strike point held on %d/%d keys"):format(held, total), held == total, bad)
  check("machine readout", r.machine:match("page 1%s+line 5 of 54") ~= nil, vim.trim(r.machine))
  vim.fn.jobstop(chan)
end

-- 2. Page turn: 53 rows already typed, two more lines start page 2 on a fresh sheet.
do
  local chan, lua = child(200, 40)
  lua("local t = {} for i = 1, 53 do t[i] = 'line ' .. i end vim.api.nvim_buf_set_lines(0, 0, -1, false, t)"
    .. " vim.cmd('normal! G$') require('platen').enable()")
  for _, k in ipairs({ "A", "<CR>", "p", "<CR>", "q" }) do
    vim.rpcrequest(chan, "nvim_input", k); vim.wait(20)
  end
  local r = lua(probe)
  local sheet_row = lua("return vim.api.nvim_win_get_config(require('platen')._state().sheet).row")
  check("page turn: readout says page 2, line 1", r.machine:match("page 2%s+line 1 of 54") ~= nil, vim.trim(r.machine))
  check("page turn: fresh sheet edge = strike row - top margin", sheet_row == r.R - 6, ("sheet row %d, R %d"):format(sheet_row, r.R))
  check("page turn: still on strike point", r.x == r.S and r.y == r.R)
  vim.fn.jobstop(chan)
end

-- 3. Print fidelity: layout rows == Neovim's on-screen rows; PDF is well formed.
do
  local chan, lua = child(200, 80)
  local rows = lua([[
    local text = ...
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { text, "", "— a short line —", text })
    local pages = require("platen").layout(0)
    -- ground truth: a visible window of the same width, read off the screen grid.
    -- A split, not a float: with no UI attached (headless --embed), floats are
    -- never composited onto the grid screenstring() reads, so a float here
    -- silently reads the 200-column window behind it.
    local g = require("platen")._geometry()
    vim.cmd("topleft vsplit")
    local w = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_width(w, g.TW)
    vim.wo[w].wrap = true; vim.wo[w].linebreak = true
    vim.wo[w].number = false; vim.wo[w].signcolumn = "no"; vim.wo[w].foldcolumn = "0"
    vim.cmd("redraw")
    local top, left = unpack(vim.api.nvim_win_get_position(w))
    local truth = {}
    for row = top + 1, top + 60 do
      local s = ""
      for col = left + 1, left + g.TW do s = s .. vim.fn.screenstring(row, col) end
      s = s:gsub("%s+$", "")
      if s ~= "" or row <= #pages[1] then table.insert(truth, s) end
    end
    return { pages[1], truth }
  ]], para)
  local same = #rows[1] > 0
  for i, r in ipairs(rows[1]) do if r ~= rows[2][i] then same = false end end
  check(("print layout matches screen rows (%d rows)"):format(#rows[1]), same,
    not same and vim.inspect({ layout = rows[1], screen = rows[2] }) or nil)
  local pdf = lua([[return require("platen").pdf(require("platen").layout(0))]])
  check("pdf header/trailer", pdf:sub(1, 8) == "%PDF-1.4" and pdf:find("%%%%EOF") ~= nil)
  check("pdf uses Courier at 12pt", pdf:find("/BaseFont /Courier") ~= nil and pdf:find("/F1 12 Tf") ~= nil)
  check("em dash encoded as WinAnsi \\227", pdf:find("\\227", 1, true) ~= nil)
  vim.fn.jobstop(chan)
end

-- 4. The levers: margins and line spacing, changed while typing.
do
  local chan, lua = child(200, 40)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_input", "i")
  for ch in para:gmatch(".") do vim.rpcrequest(chan, "nvim_input", ch) end
  vim.wait(50)
  local sheet = [[
    local s = require("platen")._state()
    local g = require("platen")._geometry()
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(s.sheet), 0, -1, false)
    local cfg = vim.api.nvim_win_get_config(s.sheet)
    local typed = {}
    for i, l in ipairs(lines) do if l:match("%S") then typed[#typed + 1] = cfg.row + i - 1 end end
    return { typed = typed, R = g.R, TW = g.TW, L = g.L }
  ]]
  local before = lua(sheet)
  check("single spacing: typed rows directly above strike line",
    #before.typed == 4 and before.typed[4] == before.R - 1, vim.inspect(before.typed))

  vim.rpcrequest(chan, "nvim_command", "Platen spacing 2")
  local dbl = lua(sheet)
  local gaps_ok = #dbl.typed == 4
  for i = 2, #dbl.typed do if dbl.typed[i] - dbl.typed[i - 1] ~= 2 then gaps_ok = false end end
  check("double spacing: rows two lines apart, last one 2 above strike",
    gaps_ok and dbl.typed[4] == dbl.R - 2, vim.inspect(dbl.typed))
  local r = lua(probe)
  check("double spacing: readout line 5 of 27", r.machine:match("line 5 of 27") ~= nil, vim.trim(r.machine))
  local pdf = lua([[return require("platen").pdf(require("platen").layout(0))]])
  check("double spacing: pdf leading 24pt", pdf:find("24 TL", 1, true) ~= nil)

  vim.rpcrequest(chan, "nvim_command", "Platen spacing 1.5")
  local onehalf = lua(sheet)
  check("1.5 spacing: rows alternate 1 and 2 lines apart",
    vim.deep_equal({ onehalf.typed[2] - onehalf.typed[1], onehalf.typed[3] - onehalf.typed[2] }, { 2, 1 })
      or vim.deep_equal({ onehalf.typed[2] - onehalf.typed[1], onehalf.typed[3] - onehalf.typed[2] }, { 1, 2 }),
    vim.inspect(onehalf.typed))

  vim.rpcrequest(chan, "nvim_command", "Platen spacing 1")
  vim.rpcrequest(chan, "nvim_command", "Platen margins screenplay")
  local sp = lua(sheet)
  r = lua(probe)
  check("screenplay margins: 60-col text, left stop 15", sp.TW == 60 and r.text_x - r.sheet_x == 15)
  check("screenplay margins: still on strike point", r.x == r.S and r.y == r.R, ("x=%d S=%d"):format(r.x, r.S))

  vim.rpcrequest(chan, "nvim_command", "Platen margins 20 20")
  sp = lua(sheet)
  check("custom margins 20 20: 45-col text", sp.TW == 45 and sp.L == 20)
  local widest = lua([[
    local s = require("platen")._state(); local w = 0
    for _, l in ipairs(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(s.sheet), 0, -1, false)) do
      w = math.max(w, #vim.trim(l)) end
    return w ]])
  check("custom margins: rows above rewrapped to <= 45", widest <= 45 and widest > 30, "widest " .. widest)
  vim.fn.jobstop(chan)
end

-- Mouse: a click anywhere on the desk, scale or sheet keeps the typewriter on.
do
  local chan, lua = child(200, 40)
  lua("vim.o.mouse = 'a'; vim.api.nvim_buf_set_lines(0, 0, -1, false, { ... }); require('platen').enable()", para)
  local g = lua("return require('platen')._geometry()")
  local spots = { { 2, 5 }, { g.R - 3, 40 }, { g.R, 2 }, { g.R + 1, 50 }, { g.R + 2, 90 }, { g.R, g.S } }
  for _, rc in ipairs(spots) do
    for _, mode in ipairs({ "n", "i" }) do
      if mode == "i" then vim.rpcrequest(chan, "nvim_input", "i") end
      vim.rpcrequest(chan, "nvim_input_mouse", "left", "press", "", 0, rc[1], rc[2])
      vim.rpcrequest(chan, "nvim_input_mouse", "left", "release", "", 0, rc[1], rc[2])
      vim.wait(30)
      local st = lua([[local s = require("platen")._state()
        return { on = s ~= nil, inpage = s ~= nil and vim.api.nvim_get_current_win() == s.page }]])
      check(("click %s-mode at row %d col %d: still on, still in the page"):format(mode, rc[1], rc[2]),
        st.on and st.inpage, vim.inspect(st))
      vim.rpcrequest(chan, "nvim_input", "<Esc>")
    end
  end
  vim.rpcrequest(chan, "nvim_command", "Platen off")
  check("Platen off still turns it off", lua("return require('platen')._state() == nil"))
  vim.fn.jobstop(chan)
end

-- :checkhealth platen finds the module and reports no errors on a wide screen.
do
  local chan, lua = child(200, 40)
  vim.rpcrequest(chan, "nvim_command", "checkhealth platen")
  local text = lua("return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\\n')")
  check("checkhealth platen: found, no errors or warnings",
    text:find("Neovim", 1, true) ~= nil and not text:find("ERROR", 1, true) and not text:find("WARNING", 1, true), text)
  vim.fn.jobstop(chan)
end

-- Every key lands in order, on screens where the sheet stops short of the
-- strike point, and the cursor keeps the column it remembers. (Neovim 0.13:
-- the carriage's scroll left the cursor a column short at each soft wrap.)
do
  for _, size in ipairs({ { 200, 40 }, { 100, 14 } }) do
    for _, margins in ipairs({ "letter", "screenplay", "wide" }) do
      local chan, lua = child(size[1], size[2])
      lua("require('platen').setup({ margins = ... }); require('platen').enable()", margins)
      vim.rpcrequest(chan, "nvim_input", "i")
      for ch in para:gmatch(".") do
        vim.rpcrequest(chan, "nvim_input", ch)
        vim.wait(3)
      end
      vim.rpcrequest(chan, "nvim_input", "<Esc>0fMiO <Esc>")
      vim.wait(40)
      local got = lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]")
      check(("%s on %dx%d: a paragraph typed across the wraps reads as typed, and so does a word put in mid-line")
        :format(margins, size[1], size[2]), got == para:gsub("Muse", "O Muse", 1), got)
      vim.fn.jobstop(chan)
    end
  end
  local chan, lua = child(200, 40)
  local long = para .. " " .. para
  lua([[vim.api.nvim_buf_set_lines(0, 0, -1, false, { ..., 'short', ... })
    require('platen').setup({ screen_rows = false }) -- j and k by buffer line
    require('platen').enable()]], long)
  vim.rpcrequest(chan, "nvim_input", "gg0150ljj")
  vim.wait(60)
  local cur = lua("return vim.api.nvim_win_get_cursor(0)")
  check("j through a short line comes back to the remembered column", cur[1] == 3 and cur[2] == 150, vim.inspect(cur))
  vim.fn.jobstop(chan)
end

-- The sheet never touches the edge of the screen: desk shows on both sides
-- of the paper from the first column of a row to the last.
do
  local function desk(columns, opts)
    local chan, lua = child(columns, 30)
    lua("require('platen').setup(...); require('platen').enable()", opts or {})
    vim.rpcrequest(chan, "nvim_input", "i")
    local left, right = math.huge, math.huge
    for ch in para:sub(1, 150):gmatch(".") do
      vim.rpcrequest(chan, "nvim_input", ch)
      vim.wait(3)
      local x = lua("return vim.api.nvim_win_get_config(require('platen')._state().strip).col")
      left, right = math.min(left, x), math.min(right, columns - 85 - x)
    end
    local text = lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]")
    vim.fn.jobstop(chan)
    return left, right, text == para:sub(1, 150)
  end
  for _, columns in ipairs({ 100, 120, 160, 200 }) do
    local left, right, ok = desk(columns)
    check(("%d columns: at least 4 columns of desk each side of the sheet through two rows (least: %d left, %d right)")
      :format(columns, left, right), left >= 4 and right >= 4 and ok)
  end
  local left, right = desk(89)
  check(("89 columns: the 4 to spare are shared, 2 a side (%d left, %d right)"):format(left, right), left == 2 and right == 2)
  left, right = desk(80)
  check(("80 columns, narrower than the sheet: it starts at the left edge (%d)"):format(left), left == 0 and right < 0)
  left, right = desk(120, { gutter = 0 })
  check(("gutter = 0: the sheet travels edge to edge as before (%d left, %d right)"):format(left, right), left == 0 and right == 0)
end

-- Paging: the scroll keys and the wheel roll the paper by wrapped rows.
do
  local chan, lua = child(200, 40)
  lua([[
    local para = ...
    local t = {}
    for i = 1, 200 do t[i] = "line " .. i end
    t[150] = para -- five rows
    vim.api.nvim_buf_set_lines(0, 0, -1, false, t)
    vim.cmd("normal! 10G") require("platen").enable()
  ]], para)
  local g = lua("return require('platen')._geometry()")
  local half = math.floor(g.R / 2)
  local function after(keys)
    vim.rpcrequest(chan, "nvim_input", keys); vim.wait(40)
    local r = lua(probe)
    r.line, r.mode = lua("return vim.fn.line('.')"), lua("return vim.fn.mode()")
    return r
  end
  local function moved(label, keys, want)
    local r = after(keys)
    check(("%s: line %d, on the strike line"):format(label, want), r.line == want and r.y == r.R,
      ("line %d, row %d"):format(r.line, r.y))
  end
  moved("Ctrl-d rolls half the sheet above the strike line (" .. half .. " rows)", "<C-d>", 10 + half)
  moved("Ctrl-u rolls it back", "<C-u>", 10)
  moved("2 Ctrl-d: a count multiplies", "2<C-d>", 10 + 2 * half)
  moved("Ctrl-b from there stops at the top of the document", "<C-b>", 1)
  local r = after("5G<C-f>")
  check("Ctrl-f: the same row of the next sheet", r.line == 59 and r.machine:match("page 2%s+line 5 of 54") ~= nil,
    vim.trim(r.machine))
  moved("Ctrl-b: and back", "<C-b>", 5)
  moved("PageDown is Ctrl-f", "<PageDown>", 59)
  moved("the wheel rolls three rows", "<ScrollWheelDown>", 62)
  moved("and three back", "<ScrollWheelUp>", 59)
  moved("Ctrl-e is one row", "<C-e>", 60)
  moved("Ctrl-y is one row", "<C-y>", 59)
  r = after("150G0<C-e><C-e>")
  check("Ctrl-e inside a wrapped paragraph moves a row, not a line",
    r.line == 150 and r.machine:match("line 44 of 54") ~= nil, vim.trim(r.machine))
  r = after("20GV<C-d>")
  local sel = lua("return { vim.fn.line('v'), vim.fn.line('.') }")
  check("visual mode: Ctrl-d extends the selection", r.mode == "V" and sel[1] == 20 and sel[2] == 20 + half, vim.inspect(sel))
  r = after("<Esc>30GA<PageDown>")
  check("insert mode: PageDown rolls a sheet and keeps typing", r.mode == "i" and r.line == 84 and r.y == r.R,
    ("mode %s line %d"):format(r.mode, r.line))
  after("<Esc>")
  lua("require('platen').disable()")
  check("off: the scroll keys are Neovim's again",
    lua("return vim.fn.maparg('<C-d>', 'n') == '' and vim.fn.maparg('<ScrollWheelUp>', 'i') == ''"))
  lua("require('platen').setup({ paging = false }) vim.cmd('normal! 10G') require('platen').enable()")
  r = after("<C-d>")
  check("paging = false: Ctrl-d is left alone", lua("return vim.fn.maparg('<C-d>', 'n') == ''") and r.line == 11, "line " .. r.line)
  vim.fn.jobstop(chan)
end

io.stdout:write(fails == 0 and "ALL PASS\n" or (fails .. " FAILED\n"))
if fails > 0 then os.exit(1) end
