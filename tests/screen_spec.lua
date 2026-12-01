-- What is painted: the rows a typist sees at and above the strike line, read
-- off the screen after every key.
--   nvim --headless -u NONE -l tests/screen_spec.lua
--
-- The other specs ask Neovim where the windows and the cursor are. That is
-- not what is on the screen: a row can sit hidden under the sheet while every
-- window is where it should be. Floats are only composited onto the screen
-- grid when a UI is attached, so this spec runs the child Neovim as a real
-- terminal program on a pseudo-terminal of the wanted size, drives it over a
-- socket, and reads the composed grid with screenstring().
local root = vim.fn.getcwd()
local fails = 0
local function check(label, ok, detail)
  if not ok then fails = fails + 1 end
  io.stdout:write(("%s %s%s\n"):format(ok and "ok  " or "FAIL", label, (not ok and detail) and ("  (" .. detail .. ")") or ""))
end

local function child(columns, lines)
  local sock = vim.fn.tempname()
  local job = vim.fn.jobstart({ "nvim", "-n", "-u", "NONE", "--cmd", "set rtp^=" .. root, "--listen", sock },
    { pty = true, width = columns, height = lines, env = { TERM = "xterm-256color" }, on_stdout = function() end })
  local chan
  vim.wait(10000, function()
    local ok, c = pcall(vim.fn.sockconnect, "pipe", sock, { rpc = true })
    chan = ok and c > 0 and c or nil
    return chan ~= nil
  end, 50)
  if not chan then
    io.stdout:write("FAIL no terminal Neovim came up on a pseudo-terminal\n")
    os.exit(1)
  end
  local function lua(code, ...) return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... }) end
  -- the socket answers before startup is over: wait for the screen and the rtp
  vim.wait(5000, function() return lua("return vim.v.vim_did_enter == 1 and #vim.api.nvim_list_uis() > 0") end, 50)
  lua("vim.cmd.runtime('plugin/platen.lua')")
  return chan, lua, job
end

-- Painted rows against the document. The buffer ends at the cursor (the spec
-- only types at the end), so the rows on screen, counted up from the strike
-- line, must be the last rows of the text as Neovim wraps it. One more row
-- when the cursor has been pushed past a full row onto an empty one.
local look = [[
  vim.cmd("redraw")
  local p = require("platen"); local s = p._state(); local g = p._geometry()
  local cfg = vim.api.nvim_win_get_config(s.page)
  local function painted(r)
    local cells = {}
    for c = cfg.col + 1, cfg.col + g.TW do cells[#cells + 1] = vim.fn.screenstring(r + 1, c) end
    return (table.concat(cells):gsub("%s+$", ""))
  end
  local seen = {}
  for i = 0, 4 do seen[i + 1] = painted(g.R - i) end
  local line = vim.api.nvim_get_current_line()
  local vc = vim.fn.virtcol(".") - 1
  local pushed = #line > 0 and vim.fn.col(".") > #line and vc % g.TW == 0
  local cursor_row = cfg.row + vim.fn.winline() - 1
  local rows = {}
  for _, page in ipairs((p.layout(0))) do
    for _, r in ipairs(page) do rows[#rows + 1] = r end
  end
  if pushed then rows[#rows + 1] = "" end
  local bad
  for i = 0, math.min(4, #rows - 1) do
    if seen[i + 1] ~= rows[#rows - i] and not bad then
      bad = ("%d above the strike line: painted %q, the text is %q"):format(i, seen[i + 1], rows[#rows - i])
    end
  end
  if not bad and cursor_row ~= g.R then bad = ("cursor on row %d, strike line is %d"):format(cursor_row, g.R) end
  return { bad = bad, pushed = pushed, above = seen[2], line = line }
]]

local function keys_of(parts)
  local keys = {}
  for _, part in ipairs(parts) do
    if part:match("^<.+>$") then
      keys[#keys + 1] = part
    else
      for ch in part:gmatch(".") do keys[#keys + 1] = ch end
    end
  end
  return keys
end

-- Type the keys one at a time and look at the screen after each.
local function typed(label, columns, lines, setup, parts)
  local chan, lua, job = child(columns, lines)
  lua(setup)
  local keys = keys_of(parts)
  local good, bad, pushed, kept = 0, nil, 0, 0
  for i, k in ipairs(keys) do
    vim.rpcrequest(chan, "nvim_input", k)
    vim.wait(3)
    local r = lua(look)
    if r.bad then -- a slow machine may not have drawn yet; a real fault is still there after a pause
      vim.wait(80)
      r = lua(look)
    end
    if not r.bad then good = good + 1
    elseif not bad then bad = ("key %d %q: %s"):format(i, k, r.bad) end
    if r.pushed then
      pushed = pushed + 1
      -- the letter that filled the row is still on the screen, one row up
      if r.above ~= "" and r.line:sub(-#r.above) == r.above then kept = kept + 1 end
    end
  end
  check(("%s: the screen shows the text after %d/%d keys"):format(label, good, #keys), good == #keys, bad)
  check(("%s: a letter typed into the last column stays on screen (%d of %d)"):format(label, kept, pushed),
    pushed > 0 and kept == pushed, pushed == 0 and "no key landed in the last column; the text does not test this" or nil)
  vim.fn.jobstop(job)
end

local para = "Tell me, Muse, of the man of many ways, who was driven far journeys, after he had "
  .. "sacked Troy's sacred citadel. Many were they whose cities he saw, whose minds he learned of, "
  .. "many the pains he suffered in his spirit on the wide sea, struggling for his own life."

local scene = { "INT. KITCHEN - DAY", "<CR>",
  "Steel walks in and looks around the room slowly, taking in every last detail of it.", "<CR>",
  "<Tab>", "STEEL", "<CR>", "So much for retirement, I had plans you know, big plans for the lake.", "<CR>", "<CR>",
  "He sits at the table and waits for the kettle, which has never once been quick.", "<CR>",
  "<Tab>", "<Tab>", "CUT TO:", "<CR>", "EXT. LAKE - DAY", "<CR>", "Still water." }

local on = "require('platen').enable()"
typed("letter 160x40", 160, 40, on, { "i", para, "<CR>", "<CR>", para })
typed("letter 100x30", 100, 30, on, { "i", "x", "<CR>", para })
typed("wide 160x40", 160, 40, "require('platen').setup({ margins = 'wide' }) " .. on, { "i", para })
-- a paragraph with more rows than fit above the strike line
typed("one long paragraph 100x14", 100, 14, on, { "i", para, " ", para, " ", para })
typed("screenplay 160x40", 160, 40, on .. " vim.cmd('Platen screenplay on')", vim.list_extend({ "i" }, scene))
typed("screenplay 100x30", 100, 30, on .. " vim.cmd('Platen screenplay on')", vim.list_extend({ "i" }, scene))

-- The same last-column key with text below the cursor. The typed-at-the-end
-- cases above cannot see this one: past a full row the cursor sits on a row
-- its line does not have, and Neovim draws the next line of the buffer there.
for _, size in ipairs({ { 160, 40 }, { 100, 14 } }) do
  for _, below in ipairs({ "short next line", para }) do
    local chan, lua, job = child(size[1], size[2])
    lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, { '', ... }) require('platen').enable()", below)
    local full = ("abcdefghi "):rep(6) .. "abcde" -- 65 cells: exactly one row of the letter margins
    local rows = [[
      vim.cmd("redraw")
      local p = require("platen"); local s = p._state(); local g = p._geometry()
      local x = vim.api.nvim_win_get_config(s.page).col
      local out = {}
      for i = 0, 1 do
        local cells = {}
        for c = x + 1, x + g.TW do cells[#cells + 1] = vim.fn.screenstring(g.R - i + 1, c) end
        out[i + 1] = (table.concat(cells):gsub("%s+$", ""))
      end
      return out
    ]]
    vim.rpcrequest(chan, "nvim_input", "i" .. full); vim.wait(150)
    local r = lua(rows)
    local label = ("%dx%d, %s below"):format(size[1], size[2], #below > 20 and "a paragraph" or "a short line")
    check(label .. ": a full row with text below leaves the strike line blank, the row above it",
      r[1] == "" and r[2] == full, ("strike %q, above %q"):format(r[1], r[2]))
    vim.rpcrequest(chan, "nvim_input", "f"); vim.wait(80)
    r = lua(rows)
    check(label .. ": the next letter takes the word down with it", r[1] == "abcdef" and r[2] == vim.trim(full:sub(1, 60)),
      ("strike %q, above %q"):format(r[1], r[2]))
    vim.rpcrequest(chan, "nvim_input", "<Esc>j"); vim.wait(80)
    r = lua(rows)
    check(label .. ": and the line below is itself again once the cursor is on it",
      r[1] == below:sub(1, #r[1]) and #r[1] > 5,
      ("strike %q"):format(r[1]))
    lua("require('platen').disable()")
    check(label .. ": off leaves no marks in the buffer", lua("return #vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, {})") == 0)
    vim.fn.jobstop(job)
  end
end

-- A selection shows on the sheet. Only the strike line is a real window, so
-- Neovim highlights nothing above it; the carriage paints those rows. Read
-- which text cells of each row are drawn in a colour other than plain paper.
do
  local chan, lua, job = child(160, 40)
  lua([[
    local t = {}
    for i = 1, 20 do t[i] = "line " .. i .. " of the story" end
    t[12] = "Twelve is a long paragraph that runs on past the right margin so that it wraps onto a second row."
    t[13] = ""
    t[14] = "short"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, t)
    vim.cmd("normal! 16G0") require("platen").enable()
  ]])
  -- per row (0 = strike line, 1 = the row above, ...): the selected cells as "first-last", or "" for none
  local shade = [[
    vim.cmd("redraw")
    local p = require("platen"); local s = p._state(); local g = p._geometry()
    local x = vim.api.nvim_win_get_config(s.page).col
    local plain = vim.fn.screenattr(g.R + 1, x) -- paper: the last cell of the left margin
    local out = {}
    for i = 0, 5 do
      local first, last
      for c = 0, g.TW - 1 do
        local cursor = i == 0 and c == vim.fn.wincol() - 1
        if not cursor and vim.fn.screenattr(g.R - i + 1, x + c + 1) ~= plain then first = first or c; last = c end
      end
      out[i + 1] = first and (first .. "-" .. last) or ""
    end
    return out
  ]]
  local function after(keys)
    vim.rpcrequest(chan, "nvim_input", keys); vim.wait(60)
    return lua(shade)
  end
  local function same(label, got, want)
    check(label, vim.deep_equal(got, want), "rows up from the strike line: " .. table.concat(got, " | "))
  end
  -- The cursor's own cell is left out: Neovim 0.13 shades it and 0.12 does not.
  -- Line 12 is two rows: 64 cells, then 32. Line 13 is empty, line 14 is "short".
  -- On the strike line Neovim also shades the spare cell after a wrapped row (64).
  same("no selection: nothing on the paper is shaded", after("12G0"), { "", "", "", "", "", "" })
  same("V: the strike line alone, with no key moving the cursor", after("V"), { "1-64", "", "", "", "", "" })
  same("V and four rows down: both rows of the paragraph, the empty line as one cell, and the short line",
    after("jjjj"), { "1-19", "0-4", "0-0", "0-31", "0-63", "" })
  same("Esc: the shading is gone", after("<Esc>"), { "", "", "", "", "", "" })
  same("v from the fourth letter: the rest of that row, the rows between, and up to the cursor",
    after("12G03lvjjj"), { "0-2", "0-0", "0-31", "3-63", "", "" })
  same("o: the cursor at the other end, and what was selected is below the strike line now",
    after("o"), { "4-64", "", "", "", "", "" })
  same("Esc again", after("<Esc>"), { "", "", "", "", "", "" })
  same("Ctrl-v down two, right two: a block three columns wide on three rows",
    after("15G0<C-v>jjll"), { "0-1", "0-2", "0-2", "", "", "" })
  same("a block skips the empty line, and takes its columns from the paragraph's first row only",
    after("<Esc>12G02l<C-v>14Gl"), { "2-2", "", "", "2-3", "", "" })
  after("<Esc>")
  vim.fn.jobstop(job)
end

io.stdout:write(fails == 0 and "ALL PASS\n" or (fails .. " FAILED\n"))
os.exit(fails == 0 and 0 or 1)
