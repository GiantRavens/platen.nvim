-- Nothing swallowed, whatever the key: delete, join, split, undo, put, anywhere
-- in the text, read off the painted screen after every key.
--   nvim --headless -u NONE -l tests/edit_spec.lua
--
-- tests/screen_spec.lua types at the end of the buffer, where the rows above
-- the strike line are simply the last rows of the text. This spec edits in
-- the middle of a document and goes backwards (Backspace across a wrap, a join
-- that pulls the next line up, a line deleted out from under the sheet), so
-- its oracle lays out the whole buffer itself, in a hidden window of the text
-- width, finds the cursor's row in it, and reads the rows around that row off
-- the screen: the strike line must show the cursor's row, and each row of the
-- sheet above it the row before, up to the top of the page.
local root = vim.fn.getcwd()
local fails = 0
io.stdout:setvbuf("line")
local function check(label, ok, detail)
  if not ok then fails = fails + 1 end
  io.stdout:write(("%s %s%s\n"):format(ok and "ok  " or "FAIL", label, (not ok and detail) and ("  (" .. detail .. ")") or ""))
end

local function child(columns, lines)
  local sock = vim.fn.tempname()
  -- PLATEN_INIT=path runs the child on a real config (plugins, options) instead of none
  local init = os.getenv("PLATEN_INIT") or "NONE"
  local job = vim.fn.jobstart({ "nvim", "-n", "-u", init, "--cmd", "set rtp^=" .. root, "--listen", sock },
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
  vim.wait(5000, function() return lua("return vim.v.vim_did_enter == 1 and #vim.api.nvim_list_uis() > 0") end, 50)
  lua("vim.cmd.runtime('plugin/platen.lua')")
  return chan, lua, job
end

-- The oracle. Its layout is its own: for each row of a line it searches for
-- the first character that makes Neovim count that many rows through it. It
-- calls nothing of the carriage's but its geometry and its window.
local look = [[
  local depth = ...
  -- No redraw here: read what Neovim itself left on the screen after the key,
  -- which is what the typist sees. A forced redraw would repair a stale frame.
  local p = require("platen"); local s = p._state(); local g = p._geometry()
  local win = s.page
  local buf = vim.api.nvim_win_get_buf(win)
  local x = vim.api.nvim_win_get_config(win).col
  local function painted(r)
    local cells = {}
    for c = x + 1, x + g.TW do cells[#cells + 1] = vim.fn.screenstring(r + 1, c) end
    return (table.concat(cells):gsub("%s+$", ""))
  end
  local hw = vim.api.nvim_open_win(buf, false,
    { relative = "editor", row = 0, col = 0, width = g.TW, height = 10, hide = true, style = "minimal" })
  for k, v in pairs({ wrap = true, linebreak = true, breakindent = false, showbreak = "", list = false }) do
    vim.wo[hw][k] = v
  end
  local function height(l, vc) -- rows of line l through display column vc (exclusive)
    local o = { start_row = l - 1, end_row = l - 1 }
    if vc then o.start_vcol, o.end_vcol = 0, vc end
    return vim.api.nvim_win_text_height(hw, o).all
  end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local rows, first = {}, nil -- every row of the document; the first row of the cursor's line
  for l, text in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if l == lnum then first = #rows + 1 end
    local pos, starts = vim.str_utf_pos(text), { 1 }
    local function through(i) return height(l, vim.fn.virtcol({ l, pos[i] }, 1, hw)[1]) end
    local lo = 1
    for k = 2, (text == "" and 1 or height(l)) do -- the first character on row k
      local a, b = lo, #pos
      while a < b do
        local mid = math.floor((a + b) / 2)
        if through(mid) >= k then b = mid else a = mid + 1 end
      end
      starts[k], lo = pos[a], a
    end
    for k, st in ipairs(starts) do
      rows[#rows + 1] = (text:sub(st, (starts[k + 1] or (#text + 1)) - 1):gsub("%s+$", ""))
    end
  end
  -- the cursor's row within its line, and whether it sits pushed past a full row
  local vc = vim.api.nvim_win_call(win, function() return vim.fn.virtcol(".") - 1 end)
  local within = height(lnum, vc + 1) - 1
  local wrow = math.floor(vc / g.TW)
  local pushed = wrow > within
  vim.api.nvim_win_close(hw, true)
  local dr = first + (pushed and wrow or within) -- 1-based document row of the cursor
  local rp = (dr - 1) % g.RPP -- rows of this page above the cursor
  local want = {}
  want[0] = pushed and "" or rows[dr]
  for i = 1, depth do
    want[i] = i <= rp and rows[dr - i] or ""
  end
  local bad
  for i = 0, depth do
    if g.R - i < 0 then break end
    local got = painted(g.R - i)
    if got ~= want[i] then
      bad = ("%s: painted %q, the text is %q"):format(i == 0 and "strike line" or (i .. " above"), got, want[i])
      break
    end
  end
  local crow = vim.api.nvim_win_get_config(win).row + vim.api.nvim_win_call(win, vim.fn.winline) - 1
  if not bad and crow ~= g.R then bad = ("cursor on screen row %d, strike line is %d"):format(crow, g.R) end
  return bad
]]

-- A step is one input: a key, or a whole command such as "dd" or "gJ" (the
-- screen cannot be read between the keys of one command: Neovim is waiting for
-- the rest of it). T("text") is typed text, one step per character.
local function T(text)
  local t = {}
  for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch end -- whole UTF-8 characters
  return t
end

local function rep(part, n)
  local t = {}
  for i = 1, n do t[i] = part end
  return t
end
local function cat(...)
  local out = {}
  for _, t in ipairs({ ... }) do
    if type(t) == "string" then out[#out + 1] = t else vim.list_extend(out, t) end
  end
  return out
end

-- One child per case. Each key is checked after it lands.
local SIZES = { { 160, 40 }, { 100, 14 } }
local only = os.getenv("PLATEN_CASE") -- run only the cases whose label holds this text
local function case(label, text, cursor, parts, opts)
  opts = opts or {}
  if only and not label:find(only, 1, true) then return end
  for _, size in ipairs(opts.sizes or SIZES) do
    local chan, lua, job = child(size[1], size[2])
    lua([[
      local text, cursor, setup = ...
      vim.api.nvim_buf_set_lines(0, 0, -1, false, text)
      vim.api.nvim_win_set_cursor(0, cursor)
      if setup ~= "" then loadstring(setup)() end
      require("platen").enable()
    ]], text, cursor, opts.setup or "")
    local keys = parts
    local depth = 8
    local good, bad = 0, nil
    local r = lua(look, depth)
    if r ~= vim.NIL and r then bad = "before any key: " .. r end
    for i, k in ipairs(keys) do
      vim.rpcrequest(chan, "nvim_input", k)
      vim.wait(3)
      r = lua(look, depth)
      if r ~= vim.NIL and r then
        vim.wait(80) -- a slow machine may not have drawn yet
        r = lua(look, depth)
      end
      if r == vim.NIL or not r then
        good = good + 1
      elseif not bad then
        local line = lua("local w = require('platen')._state().page; return vim.api.nvim_win_get_cursor(w)")
        bad = ("key %d %q (cursor %d,%d): %s"):format(i, k, line[1], line[2], r)
      end
    end
    check(("%s, %dx%d: the screen shows the text after %d/%d keys"):format(label, size[1], size[2], good, #keys),
      bad == nil, bad)
    vim.fn.jobstop(job)
  end
end

-- A document: short lines, and paragraphs of two and three rows at the letter
-- width (65). Rows of each paragraph are word-wrapped (linebreak).
local P2 = "The lake was flat as a plate that morning and the boat sat on it like a toy someone left."
local P3 = "Steel walks in and looks around the room slowly, taking in every last detail of it, "
  .. "the kettle, the chairs, the window over the sink, the calendar that stopped in March."
local DOC = { "INT. KITCHEN - DAY", "", P3, "", "short one", P2, "", P3, "the end" }

-- Backspace at the end of a wrapped line: the cursor walks back across the
-- wrap and the line loses a row.
case("Backspace from the end of a three-row paragraph", DOC, { 8, 0 }, cat("A", rep("<BS>", 110)))
case("Backspace from the end of a two-row paragraph, lines below", DOC, { 6, 0 }, cat("A", rep("<BS>", 40)))
-- Backspace at the start of a line joins it to the line above.
case("Backspace at the start of lines, joining upward", DOC, { 9, 0 }, cat("I", rep("<BS>", 12)))
case("Backspace joins a paragraph onto a short line", DOC, { 6, 0 }, cat("I", rep("<BS>", 3)))
-- Delete at the end of a line pulls the next line up.
case("Delete at the end of a line, pulling lines up", DOC, { 5, 0 }, cat("A", rep("<Del>", 8)))
case("Delete at the end of a paragraph's last row", DOC, { 3, 0 }, cat("A", rep("<Del>", 4)))
-- Normal-mode deletes.
case("x at the end of a paragraph, again and again", DOC, { 8, 0 }, cat("$", rep("x", 40)))
case("X back across a wrap", DOC, { 3, 0 }, cat("$", rep("X", 90)))
case("J and gJ", DOC, { 1, 0 }, { "J", "J", "J", "gJ", "J", "u", "u", "<C-r>" })
case("dd from the middle, then undo and redo", DOC, { 6, 0 }, { "dd", "dd", "dd", "u", "u", "<C-r>", "u", "u" })
case("dd on the last line, the cursor climbs", DOC, { 9, 0 }, { "dd", "dd", "dd", "u" })
case("D, C and S on a wrapped paragraph", DOC, { 8, 30 }, { "D", "u", "C", "x", "<Esc>", "u", "S", "y", "<Esc>", "u" })
case("dw and db through a wrap", DOC, { 3, 70 }, cat(rep("dw", 6), "u", rep("db", 6), "u"))
case("Ctrl-w and Ctrl-u in Insert", DOC, { 8, 0 }, cat("A", rep("<C-w>", 12), "<C-u>", "<Esc>", "u"))
-- Making lines.
case("Enter in the middle of a paragraph, then Backspace it away", DOC, { 3, 40 },
  cat("i", "<CR>", "<CR>", "<BS>", "<BS>", "<Esc>"))
case("o and O, typed into, then undone", DOC, { 6, 0 }, cat("o", T("new line"), "<Esc>", "O", T("above"), "<Esc>", "u", "u"))
case("yank a paragraph and put it", DOC, { 3, 0 }, { "yy", "p", "P", "u", "u", "5G", "p" })
-- Typing in the middle pushes words across a wrap; deleting pulls them back.
case("type in the middle of a paragraph, then delete it", DOC, { 3, 10 },
  cat("i", T("a few more words to push it over "), rep("<BS>", 34)))
case("Backspace at the wrap point itself", DOC, { 6, 0 }, cat("A", rep("<BS>", 30), T("words come back")))
-- Typed, then taken back: the text was never set, the carriage made every row
-- of it, and the end of the buffer is right there (nothing below to show).
local FULL = ("abcdefghi "):rep(6) .. "abcde" -- 65 cells: one full row of the letter margins
case("type a paragraph at the end, then Backspace all of it", { "INT. KITCHEN - DAY", "", P2 }, { 3, 0 },
  cat("A", "<CR>", "<CR>", T(P3), rep("<BS>", #P3 + 2)))
case("fill a row exactly, Backspace out of the pushed row, type again", { "above", "" }, { 2, 0 },
  cat("A", T(FULL), "<BS>", "<BS>", T("ef"), T("ghij"), rep("<BS>", 6), T(" more")))
case("fill a row exactly with lines below, then Backspace", cat({ "above", "" }, DOC), { 2, 0 },
  cat("i", T(FULL), "<BS>", "<BS>", T("e"), rep("<BS>", 3)))
case("Delete at the end of a typed line, pulling the next one up", { "first", "", "second line", "third" }, { 1, 0 },
  cat("A", T(" and more"), "<Del>", "<Del>", "<Del>", "<Del>"))
case("Backspace through a blank line between paragraphs", { P2, "", P3 }, { 3, 0 }, cat("I", rep("<BS>", 4)))
case("Esc then x and X at the end of a typed paragraph", { "top" }, { 1, 0 },
  cat("A", "<CR>", T(P3), "<Esc>", rep("x", 3), rep("X", 30), "u"))
case("Backspace at the end of the buffer's last line", DOC, { 9, 0 }, cat("A", rep("<BS>", 9), "<BS>", "<BS>", "<BS>"))

-- Across a page break: 54 rows to a letter page. Lines 1-50 are one row each,
-- then paragraphs, so the break falls inside a paragraph and the edits below
-- move the cursor and the text back and forth over it.
local LONG = {}
for i = 1, 50 do LONG[i] = "line " .. i end
vim.list_extend(LONG, { P2, P3, "", P3, "after", P2, "the end" })
local MORE = { sizes = { { 160, 40 }, { 120, 35 }, { 200, 60 }, { 90, 24 } } }
case("page break: Backspace from the end of a paragraph across it", LONG, { 52, 0 }, cat("A", rep("<BS>", 175)), MORE)
case("page break: Backspace at line starts joining over it", LONG, { 54, 0 }, cat("I", rep("<BS>", 4)), MORE)
case("page break: dd and J over it, undone", LONG, { 50, 0 },
  { "dd", "dd", "J", "J", "u", "u", "u", "u", "gk", "gk", "dd", "u" }, MORE)
case("page break: Delete at line ends over it", LONG, { 49, 0 }, cat("A", rep("<Del>", 6)), MORE)
case("page break: type on the first row of page 2, then Backspace", LONG, { 53, 0 },
  cat("I", T("more words at the start "), rep("<BS>", 30)), MORE)

-- The same edits on the screenplay margins, with screenplay mode on.
case("screenplay: Backspace from the end of action", DOC, { 8, 0 }, cat("A", rep("<BS>", 110)),
  { setup = "require('platen').setup({ margins = 'screenplay' })", sizes = { { 160, 40 } } })
case("screenplay: Delete at the end of a line", DOC, { 5, 0 }, cat("A", rep("<Del>", 8)),
  { setup = "require('platen').setup({ margins = 'screenplay' })", sizes = { { 160, 40 } } })

-- Many actions: a seeded random walk of keys, the screen checked after each.
-- Lines start near the row edges (64, 65, 66 cells, one ending in a space),
-- where a key changes how many rows a line has. A failure names its seed and
-- key, and PLATEN_SEED=n reruns that walk.
local EDGE = { ("x"):rep(64), FULL, FULL .. "y", ("word "):rep(13), P2, "", "short", P3, ("abc "):rep(16) .. "z" }
local function walk(seed, n)
  math.randomseed(seed)
  local insert = { T("a"), T(" "), T("word "), { "<BS>" }, { "<BS>" }, { "<Del>" }, { "<CR>" }, { "<Left>" },
    { "<Right>" }, { "<Up>" }, { "<Down>" }, { "<End>" }, { "<Home>" }, { "<C-w>" } }
  local normal = { "x", "X", "dd", "J", "gJ", "u", "<C-r>", "gj", "gk", "w", "b", "$", "0", "D", "dw", "p", "P", "yy" }
  local steps, mode = {}, "n"
  while #steps < n do
    if mode == "n" then
      if math.random() < 0.3 then
        local enter = ({ "i", "a", "A", "I", "o", "O" })[math.random(6)]
        steps[#steps + 1], mode = enter, "i"
      else
        steps[#steps + 1] = normal[math.random(#normal)]
      end
    elseif math.random() < 0.08 then
      steps[#steps + 1], mode = "<Esc>", "n"
    else
      vim.list_extend(steps, insert[math.random(#insert)])
    end
  end
  return steps
end
local seed0 = tonumber(os.getenv("PLATEN_SEED") or "")
for _, seed in ipairs(seed0 and { seed0 } or { 1, 2, 3, 4, 5, 6 }) do
  case(("random walk, seed %d"):format(seed), EDGE, { 2, 0 }, walk(seed, 400),
    { sizes = { ({ { 160, 40 }, { 100, 14 }, { 120, 35 } })[seed % 3 + 1] } })
end

-- Screenplay mode: real elements typed with Tab and Enter (dialogue is hard
-- wrapped at its own margin, elements are indented with spaces), then taken
-- apart at random: Backspace and Delete through indents, cues and wraps.
local SCENE = cat("i", T("INT. KITCHEN - DAY"), "<CR>",
  T("Steel walks in and looks around the room slowly, taking in every last detail of it."), "<CR>",
  "<Tab>", T("STEEL"), "<CR>", T("So much for retirement, I had plans you know, big plans for the lake."), "<CR>",
  "<CR>", T("He sits at the table and waits for the kettle."), "<Esc>")
local SP = { setup = "require('platen').setup({ margins = 'screenplay' }) require('platen.screenplay').attach(0)" }
case("screenplay: type a scene, then Backspace all of it", { "" }, { 1, 0 }, cat(SCENE, "A", rep("<BS>", 260)),
  vim.tbl_extend("force", SP, { sizes = { { 160, 40 }, { 100, 14 } } }))
case("screenplay: type a scene, then Delete from the top", { "" }, { 1, 0 }, cat(SCENE, "gg0i", rep("<Del>", 260)),
  vim.tbl_extend("force", SP, { sizes = { { 160, 40 } } }))
for _, seed in ipairs(seed0 and {} or { 11, 12, 13 }) do
  case(("screenplay: a scene, then random walk, seed %d"):format(seed), { "" }, { 1, 0 }, cat(SCENE, walk(seed, 300)),
    vim.tbl_extend("force", SP, { sizes = { ({ { 160, 40 }, { 100, 14 }, { 120, 35 } })[seed % 3 + 1] } }))
end

-- A held key: auto-repeat delivers keys faster than Neovim draws, and while
-- typeahead is pending CursorMovedI and TextChangedI wait. A burst is one
-- step of many keys; the screen is read only when the burst has landed.
local function burst(key, n) return { key:rep(n) } end
local function bursts(key, n, k) -- k bursts of n
  local t = {}
  for i = 1, k do t[i] = key:rep(n) end
  return t
end
case("held Backspace from the end of a paragraph", DOC, { 8, 0 }, cat("A", bursts("<BS>", 7, 16)))
case("held Backspace, one long burst over two wraps", DOC, { 8, 0 }, cat("A", burst("<BS>", 100)))
case("held Delete at the end of a line", DOC, { 5, 0 }, cat("A", bursts("<Del>", 3, 4)))
case("held Backspace over a page break", LONG, { 52, 0 }, cat("A", bursts("<BS>", 9, 19)), MORE)
case("held x, held X", DOC, { 8, 0 }, cat("$", bursts("x", 5, 4), bursts("X", 8, 6)))
case("typing fast, then held Backspace", { "top", "" }, { 2, 0 },
  cat("A", { P3:sub(1, 60) }, { P3:sub(61) }, bursts("<BS>", 6, 30)))
case("screenplay: a scene typed in bursts, then held Backspace", { "" }, { 1, 0 },
  cat("i", { "INT. KITCHEN - DAY<CR>Steel walks in and looks around the room slowly, taking in every last detail." },
    { "<CR><Tab>STEEL<CR>So much for retirement, I had plans you know, big plans for the lake.<CR>" },
    bursts("<BS>", 8, 25)), vim.tbl_extend("force", SP, { sizes = { { 160, 40 }, { 100, 14 } } }))

-- Multibyte text, one cell a character: em dashes, curly quotes, accents.
-- Bytes and columns part company here.
local UNI = "\u{201C}Caf\u{e9} au lait\u{201D}\u{2014}she said it twice\u{2014}\u{201C}and a "
  .. "cr\u{e8}me br\u{fb}l\u{e9}e, if it\u{2019}s not too late.\u{201D} The waiter\u{2019}s face said it was."
case("multibyte: Backspace from the end across the wrap", { "above", UNI, "below" }, { 2, 0 },
  cat("A", rep("<BS>", 80)))
case("multibyte: Delete at the end, x and X across the wrap", { UNI, UNI, "end" }, { 1, 0 },
  cat("A", "<Del>", "<Del>", "<Esc>", rep("X", 70), "u", "0", rep("x", 20)))
case("multibyte: typed, then held Backspace", { "top", "" }, { 2, 0 }, cat("A", T(UNI), bursts("<BS>", 9, 14)))

io.stdout:write(fails == 0 and "ALL PASS\n" or (fails .. " FAILED\n"))
os.exit(fails == 0 and 0 or 1)
