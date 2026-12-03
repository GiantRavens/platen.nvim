-- Screenplay mode: real keystrokes over RPC into a child Neovim with the
-- carriage up, then the buffer, the stops and the print layout are checked.
--   nvim --headless -u NONE -l tests/screenplay_spec.lua
local root = vim.fn.getcwd()
local fails = 0
local function check(label, ok, detail)
  if not ok then fails = fails + 1 end
  io.stdout:write(("%s %s%s\n"):format(ok and "ok  " or "FAIL", label, (not ok and detail) and ("  (" .. detail .. ")") or ""))
end

local function child(opts)
  local chan = vim.fn.jobstart({ "nvim", "--embed", "--headless", "-n", "-u", "NONE", "--cmd", "set rtp^=" .. root }, { rpc = true })
  local function lua(code, ...) return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... }) end
  lua("vim.o.columns, vim.o.lines = 200, 40; vim.cmd.runtime('plugin/platen.lua')")
  if opts and opts.name then lua("vim.api.nvim_buf_set_name(0, ...)", opts.name) end
  return chan, lua
end

-- Type a string a key at a time, as a person would; "<...>" goes as one key.
local function typer(chan)
  return function(s)
    local i = 1
    while i <= #s do
      local key = s:sub(i, i)
      if key == "<" then
        local j = s:find(">", i, true)
        key = s:sub(i, j)
        i = j
      end
      vim.rpcrequest(chan, "nvim_input", key)
      vim.wait(4)
      i = i + 1
    end
    vim.wait(30)
  end
end

local function lines(lua) return lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)") end
local function indent(s) return #s:match("^ *") end
local function show(t) return "\n" .. table.concat(vim.tbl_map(function(l) return "|" .. l .. "|" end, t), "\n") end

-- Fountain's reading of a dialogue block (spec: fountain.io/syntax): after a
-- character line, a line wrapped in ( ) is a parenthetical, anything else up
-- to the blank line is dialogue. Returns the problems a Fountain parser would
-- misread: a "(" line with no ")" (its tail becomes dialogue), a character
-- line with a blank after it, a speech with no blank before the next action.
local function fountain_problems(b)
  local out = {}
  local i = 1
  while i <= #b do
    local t = vim.trim(b[i])
    local blank_before = i == 1 or vim.trim(b[i - 1]) == ""
    local is_char = t ~= "" and t == t:upper() and t:match("%a") and not t:match("^%u%u%u?[%./ ]")
      and not t:match("TO:$") and #b[i]:match("^ *") == 22
    if blank_before and is_char then
      if not b[i + 1] or vim.trim(b[i + 1]) == "" then
        out[#out + 1] = ("line %d: character with nothing after it"):format(i)
      end
      local j = i + 1
      while b[j] and vim.trim(b[j]) ~= "" do
        local u = vim.trim(b[j])
        if u:sub(1, 1) == "(" and u:sub(-1) ~= ")" then
          out[#out + 1] = ("line %d: parenthetical not closed on its line"):format(j)
        end
        j = j + 1
      end
      i = j
    else
      i = i + 1
    end
  end
  return out
end

local speech = "They are coming out of the woodwork, everybody we ever put away, "
  .. "and every one of them wants a piece of us."

-- 1. A whole scene, start to finish.
do
  local chan, lua = child()
  local type = typer(chan)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  check("screenplay mode sets the screenplay margins", lua("return require('platen')._geometry().TW") == 60)
  type("i")
  type("int. kitchen - night<CR>")
  type("Steel enters, phone to his ear.<CR>")
  type("<Tab>steel<Tab>starting the engine<CR>")
  type(speech .. "<CR>")
  type("<Tab><Tab>cut to:<CR>")
  type("ext. pool - day<Esc>")
  local b = lines(lua)
  local want_head = {
    "INT. KITCHEN - NIGHT", "", "Steel enters, phone to his ear.", "",
    string.rep(" ", 22) .. "STEEL", string.rep(" ", 16) .. "(starting the engine)",
  }
  local head_ok = true
  for i, w in ipairs(want_head) do head_ok = head_ok and b[i] == w end
  check("scene heading flush and uppercase; action; character at 22; parenthetical at 16 and closed", head_ok, show(b))

  local d, words, ok_d = {}, {}, true
  local i = 7
  while b[i] and b[i] ~= "" do
    d[#d + 1] = b[i]
    ok_d = ok_d and indent(b[i]) == 10 and #b[i] <= 45
    i = i + 1
  end
  for _, l in ipairs(d) do words[#words + 1] = vim.trim(l) end
  check(("dialogue: %d lines, each at the 10 stop and within column 45"):format(#d), #d >= 3 and ok_d, show(d))
  check("dialogue: every word kept across the breaks", table.concat(words, " ") == speech, table.concat(words, " "))

  check("blank line after dialogue, then the transition", b[i] == "", show(b))
  local tr = b[i + 1] or ""
  check("CUT TO: lands flush right, ending on the right margin (indent 53)",
    tr == string.rep(" ", 53) .. "CUT TO:", "|" .. tr .. "|")
  check("transition is followed by a blank line and a scene heading typed uppercase",
    b[i + 2] == "" and b[i + 3] == "EXT. POOL - DAY", show(b))

  -- Print takes the layout as typed: same stops on paper.
  local pages = lua("return require('platen').layout()")
  local rows = pages[1]
  local found
  for _, r in ipairs(rows) do if r:match("CUT TO:") then found = r end end
  check("print layout keeps the transition flush right", found == tr, found)
  vim.fn.jobstop(chan)
end

-- 2. Tab on an empty line cycles; Shift-Tab goes back; Enter on empty leaves the element.
do
  local chan, lua = child()
  local type = typer(chan)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  local el = function() return lua("return require('platen.screenplay').element(0, vim.fn.line('.'))") end
  type("i")
  local seen = { el() }
  for _ = 1, 5 do type("<Tab>"); seen[#seen + 1] = el() end
  check("Tab cycles action, character, transition, scene, shot, action",
    table.concat(seen, " ") == "action character transition scene shot action", table.concat(seen, " "))
  type("<S-Tab>")
  check("Shift-Tab goes back to shot", el() == "shot", el())
  type("close on the phone<CR>")
  local b = lines(lua)
  check("shot typed uppercase, then a blank line and action", b[1] == "CLOSE ON THE PHONE" and b[2] == "" and el() == "action", show(b))

  type("<Tab>brick<CR>")
  check("Enter after a character goes to dialogue, no blank line", el() == "dialogue" and #lines(lua) == 4, show(lines(lua)))
  type("<Tab>")
  check("Tab on an empty dialogue line makes a parenthetical", el() == "paren"
    and lines(lua)[4] == string.rep(" ", 16) .. "(", show(lines(lua)))
  type("<Tab>")
  check("Tab on an empty parenthetical goes back to dialogue", el() == "dialogue", el())
  type("<CR>")
  check("Enter on an empty dialogue line leaves it: a blank line, then an empty action line", el() == "action"
    and lines(lua)[4] == "" and lines(lua)[5] == "", show(lines(lua)))
  type("He hangs up.<Esc>")
  check("action typed as written, a blank line after the speaker (Fountain)",
    lines(lua)[5] == "He hangs up.", show(lines(lua)))
  vim.fn.jobstop(chan)
end

-- 2b. Typeahead: keys sent in one batch (a macro, a fast typist) keep their order.
do
  local chan, lua = child()
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  vim.rpcrequest(chan, "nvim_input", "iabc def<Left><Left><Left><CR>XY<Tab>Z<Esc>")
  vim.wait(80)
  local b = lines(lua)
  check("batched keys: Enter mid-line splits, Tab in text inserts, in order",
    b[1] == "abc " .. "" or b[1] == "abc", show(b))
  check("batched keys: the rest lands on the new line", b[2] and b[2]:match("^XY%s+Zdef$") ~= nil, show(b))
  vim.rpcrequest(chan, "nvim_command", "normal! Go")
  vim.rpcrequest(chan, "nvim_input", "<Esc>qqi<Tab>x<CR><Esc>q")
  vim.wait(80)
  local n = #lines(lua)
  vim.rpcrequest(chan, "nvim_input", "G@q")
  vim.wait(120)
  check("a recorded macro replays Tab and Enter", #lines(lua) > n, show(lines(lua)))
  vim.fn.jobstop(chan)
end

-- 2d. Dot-repeat: "." replays an insert that used Tab and Enter, exactly.
do
  local chan, lua = child()
  local type = typer(chan)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  type("i<Tab>steel<CR>Hi.<Esc>")
  local once = lines(lua)
  lua("vim.api.nvim_buf_set_lines(0, -1, -1, false, { '' })")
  type("G.")
  local b = lines(lua)
  check("speech typed once: character at 22, dialogue at 10",
    once[1] == string.rep(" ", 22) .. "STEEL" and once[2] == string.rep(" ", 10) .. "Hi.", show(once))
  check("'.' on a new line types the same character and dialogue again",
    b[3] == once[1] and b[4] == once[2] and #b == 4, show(b))

  lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, { '' })")
  type("i<Tab><Tab>cut to:<CR>ext. pool - day<Esc>")
  once = lines(lua)
  lua("vim.api.nvim_buf_set_lines(0, -1, -1, false, { '' })")
  type("G.")
  b = lines(lua)
  local tr = string.rep(" ", 53) .. "CUT TO:"
  check("transition typed once: flush right, blank, scene heading",
    once[1] == tr and once[2] == "" and once[3] == "EXT. POOL - DAY", show(once))
  check("'.' replays the transition flush right and the scene heading uppercase",
    b[4] == tr and b[5] == "" and b[6] == "EXT. POOL - DAY" and #b == 6, show(b))

  lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, { string.rep(' ', 22) .. 'STEEL' })")
  type("A<CR>They are coming out of the woodwork, everybody we ever put away.<Esc>")
  once = lines(lua)
  lua("vim.api.nvim_buf_set_lines(0, -1, -1, false, { '', string.rep(' ', 22) .. 'BRICK' })")
  type("G.")
  b = lines(lua)
  local same = #b == 2 * #once + 1
  for i = 2, #once do same = same and b[#once + 2 + i - 1] == once[i] end
  check(("'.' rewraps replayed dialogue at 45 like the first time (%d lines)"):format(#once - 1),
    #once >= 3 and same, show(b))
  vim.fn.jobstop(chan)
end

-- 2c. Clean output: paste is uppercased, no lines of bare spaces, wrapped parenthetical hangs.
do
  local chan, lua = child()
  local type = typer(chan)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  type("i<Tab>")
  lua("vim.api.nvim_paste('steel', false, -1)")
  type("<Esc>")
  check("pasted character name is uppercased on leaving insert", lines(lua)[1] == string.rep(" ", 22) .. "STEEL",
    show(lines(lua)))
  type("A<CR><Esc>")
  check("Esc on a fresh dialogue line leaves an empty line, not spaces", lines(lua)[2] == "", show(lines(lua)))
  lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, { string.rep(' ', 22) .. 'STEEL' })")
  type("A<Tab>starting the engine and looking back over his shoulder<CR>Go.<Esc>")
  local b = lines(lua)
  local hang = true
  for i = 3, #b - 1 do hang = hang and #b[i]:match("^ *") == 17 end
  check("a wrapped parenthetical opens at 16 and hangs at 17 inside the (", b[2]:match("^                %(") ~= nil
    and #b >= 4 and hang and b[#b - 1]:match("%)$") ~= nil, show(b))
  vim.fn.jobstop(chan)
end

-- 2e. Fountain buffer: a long parenthetical stays one line, and the whole
-- scene reads clean by Fountain's dialogue-block rules.
do
  local chan, lua = child({ name = "brick.fountain" })
  local type = typer(chan)
  lua("require('platen').enable()")
  type("i<Tab>steel<Tab>starting the engine and looking back over his shoulder<CR>")
  type(speech .. "<CR><Tab>brick<CR>Go.<Esc>")
  local b = lines(lua)
  check("fountain: the long parenthetical is one line, opened and closed",
    b[2] == string.rep(" ", 16) .. "(starting the engine and looking back over his shoulder)", show(b))
  check("fountain: dialogue after it still breaks at 45", b[3] and #b[3] <= 45 and #b[4] <= 45, show(b))
  local probs = fountain_problems(b)
  check("fountain: the scene reads clean by Fountain's dialogue-block rules", #probs == 0,
    table.concat(probs, "; ") .. show(b))
  vim.fn.jobstop(chan)

  -- the same keys in a plain buffer wrap the parenthetical, which the checker flags:
  -- proof the checker sees the misparse it guards against
  chan, lua = child()
  type = typer(chan)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  type("i<Tab>steel<Tab>starting the engine and looking back over his shoulder<CR>Go.<Esc>")
  b = lines(lua)
  check("plain buffer: the parenthetical wraps typewriter-style, and the checker flags it for Fountain",
    #b >= 4 and #fountain_problems(b) > 0, show(b))
  vim.fn.jobstop(chan)
end

-- 2f. Page numbers, studio style, in the printed PDF only: none on page 1,
-- "2." from page 2, ending on the right margin (column 75 = 540pt) half an
-- inch down (baseline 747pt).
do
  local function streams(pdf) -- content streams, in page order
    local out = {}
    for body in pdf:gmatch("stream\n(.-)\nendstream") do out[#out + 1] = body end
    return out
  end
  local function numbers(stream) -- every page-number text block in a stream
    local out = {}
    for x, y, label in stream:gmatch("BT /F1 12 Tf ([%d%.]+) ([%d%.]+) Td %(([^)]*)%) Tj ET") do
      out[#out + 1] = { x = tonumber(x), y = tonumber(y), label = label }
    end
    return out
  end
  local chan, lua = child()
  lua("local t = {} for i = 1, 120 do t[i] = 'line ' .. i end vim.api.nvim_buf_set_lines(0, 0, -1, false, t)")
  vim.rpcrequest(chan, "nvim_command", "Platen margins screenplay")
  local path = vim.fn.tempname() .. ".pdf"
  lua("require('platen').print(...)", path)
  local f = assert(io.open(path, "rb")); local pdf = f:read("a"); f:close()
  local s = streams(pdf)
  check(("screenplay print: 120 rows make 3 pages of 55 (%d)"):format(#s), #s == 3)
  local n1, n2, n3 = numbers(s[1] or ""), numbers(s[2] or ""), numbers(s[3] or "")
  check("page 1: no page number", #n1 == 0, vim.inspect(n1))
  local two = n2[1] or {}
  check("page 2: '2.' ending on the right margin (540pt), baseline 0.5in down (747pt)",
    #n2 == 1 and two.label == "2." and math.abs(two.x + 2 * 7.2 - 540) < 0.01 and math.abs(two.y - 747) < 0.01,
    vim.inspect(n2))
  check("page 3: '3.' in the same place", #n3 == 1 and n3[1].label == "3."
    and math.abs(n3[1].x + 2 * 7.2 - 540) < 0.01 and math.abs(n3[1].y - 747) < 0.01, vim.inspect(n3))
  check("the first typed row stays below the number (row 6, baseline 711pt)",
    (s[2] or ""):find("108.00 711.00 Td", 1, true) ~= nil)

  vim.rpcrequest(chan, "nvim_command", "Platen margins letter")
  lua("require('platen').print(...)", path)
  f = assert(io.open(path, "rb")); pdf = f:read("a"); f:close()
  local any = 0
  for _, st in ipairs(streams(pdf)) do any = any + #numbers(st) end
  check("letter margins: no page numbers", any == 0 and #streams(pdf) >= 3, tostring(any))
  os.remove(path)

  -- An output step only: the buffer holds what was typed, nothing more.
  check("the buffer carries no page numbers", lua("return #vim.tbl_filter(function(l) return l:match('^%s*%d+%.$') end, "
    .. "vim.api.nvim_buf_get_lines(0, 0, -1, false))") == 0)
  vim.fn.jobstop(chan)
end

-- 3. Mode on and off; a .fountain buffer turns it on when the carriage rolls in.
do
  local chan, lua = child()
  lua("vim.bo.textwidth = 72; vim.bo.formatoptions = 'cq'; vim.bo.shiftwidth = 4; vim.bo.indentexpr = 'nvim_treesitter#indent()'")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay off")
  local st = lua([[return { tw = vim.bo.textwidth, fo = vim.bo.formatoptions, sw = vim.bo.shiftwidth, ie = vim.bo.indentexpr,
    tab = #vim.tbl_filter(function(m) return m.lhs == "<Tab>" end, vim.api.nvim_buf_get_keymap(0, "i")) }]])
  check("screenplay off restores textwidth, formatoptions, shiftwidth, indentexpr and drops the maps",
    st.tw == 72 and st.fo == "cq" and st.sw == 4 and st.ie == "nvim_treesitter#indent()" and st.tab == 0, vim.inspect(st))
  check("screenplay off puts the margins back", lua("return require('platen').config.margins") == "letter")

  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  vim.rpcrequest(chan, "nvim_command", "edit " .. vim.fn.tempname() .. ".txt")
  check("a buffer reused by :edit is not left marked as attached",
    not lua("return require('platen.screenplay').is_attached(0)"))
  vim.fn.jobstop(chan)

  chan, lua = child({ name = "brick.fountain" })
  lua("require('platen').enable()")
  local f = lua("return { sp = require('platen.screenplay').is_attached(0), tw = require('platen')._geometry().TW }")
  check(".fountain buffer: carriage rolls in with screenplay margins and mode", f.sp and f.tw == 60, vim.inspect(f))
  vim.rpcrequest(chan, "nvim_command", "Platen off")
  f = lua("return { sp = require('platen.screenplay').is_attached(0), m = require('platen').config.margins }")
  check(".fountain buffer: rolling out undoes the margins and the mode it set", not f.sp and f.m == "letter",
    vim.inspect(f))
  vim.fn.jobstop(chan)
end

-- 4. A script ends on a transition left with Esc, not Enter.
do
  local chan, lua = child()
  local type = typer(chan)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  type("iBrick floats.<CR><Tab><Tab>fade out.<Esc>")
  local b = lines(lua)
  check("FADE OUT. left with Esc lands flush right (indent 51), as Enter would leave it",
    b[#b] == string.rep(" ", 51) .. "FADE OUT.", show(b))
  type("A<Esc>")
  check("entering and leaving the line again does not move it", lines(lua)[#b] == b[#b], show(lines(lua)))
  type("othe end of a very long transition:<Esc>") -- o keeps the stop of the line above
  b = lines(lua)
  check("a long transition left with Esc stops at indent 40, still a transition",
    indent(b[#b]) == 40 and lua("return require('platen.screenplay').element(0, ...)", #b) == "transition", show(b))
  vim.fn.jobstop(chan)
end

-- 5. A "." replay that moves from one element to another wraps each at its
-- own edge. (Neovim 0.13 does not run InsertCharPre during a replay, and the
-- edge used to be set from there; it is 'formatexpr' now.)
do
  local scene = { string.rep(" ", 22) .. "STEEL", string.rep(" ", 10) .. "Hi.", "", string.rep(" ", 22) .. "BRICK",
    string.rep(" ", 10) .. "Yo." }
  local function replayed(keys, name)
    local chan, lua = child(name and { name = name })
    local type = typer(chan)
    lua("require('platen').enable()")
    if not name then vim.rpcrequest(chan, "nvim_command", "Platen screenplay on") end
    lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", scene)
    type(keys .. "<Esc>")
    local once = lines(lua)
    type("G.")
    local b = lines(lua)
    vim.fn.jobstop(chan)
    local first, second = {}, {}
    for i = 3, #once - 3 do first[#first + 1] = once[i] end -- what the keys added under "Hi."
    for i = #once + 1, #b do second[#second + 1] = b[i] end -- what "." added under "Yo."
    return first, second, b
  end

  local action = "Steel walks to the window and looks out over the city for a long moment before he speaks."
  local first, second, b = replayed("ggjA<CR>" .. action)
  check("'.' from dialogue into action: the action stays one line", vim.deep_equal(first, { "", action })
    and vim.deep_equal(second, first), show(b))

  first, second, b = replayed("ggjo<Tab>quietly, almost to himself, as if nobody else were in the room<CR>Fine.", "brick.fountain")
  check("'.' of a long parenthetical in a Fountain file: one line both times",
    #first == 2 and first[1]:match("^ +%(quietly.*room%)$") and vim.deep_equal(second, first), show(b))

  first, second, b = replayed("ggjo<Tab>quietly, almost to himself, as if nobody else were in the room<CR>Fine.")
  check("'.' of a long parenthetical elsewhere: wrapped at 40, hung at 17, the same both times",
    #first == 4 and indent(first[1]) == 16 and indent(first[2]) == 17 and indent(first[3]) == 17 and #first[1] <= 40
      and #first[2] <= 40 and first[3]:sub(-1) == ")" and vim.deep_equal(second, first), show(b))

  first, second, b = replayed("ggjA<CR><Tab><Tab>dissolve to the next morning:<CR>ext. a very long scene heading location name here - day")
  check("'.' of a long transition and scene heading: each one line, the same both times",
    #first == 4 and vim.trim(first[2]) == "DISSOLVE TO THE NEXT MORNING:"
      and first[4] == "EXT. A VERY LONG SCENE HEADING LOCATION NAME HERE - DAY" and vim.deep_equal(second, first), show(b))

  -- a visual-block insert reaches every line of the block
  local chan, lua = child()
  local type = typer(chan)
  lua("require('platen').enable()")
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  local d = string.rep(" ", 10) .. "aaa bbb ccc ddd eee fff ggg hhh"
  lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", { string.rep(" ", 22) .. "STEEL", d, d })
  type("ggj0w<C-v>jIZZ <Esc>")
  b = lines(lua)
  local want = string.rep(" ", 10) .. "ZZ aaa bbb ccc ddd eee fff ggg hhh"
  check("a visual-block insert reaches every line of the block", #b == 3 and b[2] == want and b[3] == want, show(b))
  vim.fn.jobstop(chan)
end

-- The readout below the ruler names the element the cursor's line is, as a
-- script names it, after every key: Tab cycling an empty line, Enter moving
-- on, and nothing at all once screenplay mode is off.
do
  local chan, lua = child()
  local type = typer(chan)
  lua("require('platen').enable()")
  local function shown()
    return lua([[
      local s = require("platen")._state()
      local row = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(s.machine), 1, 2, false)[1] or ""
      return vim.trim(row):match("^(%u[%u ]*%u)    page") or ""
    ]])
  end
  check("readout: no element name with screenplay mode off", shown() == "", shown())
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay on")
  check("readout: ACTION on an empty line once the mode is on", shown() == "ACTION", shown())
  local seen = {}
  type("i")
  for _ = 1, 5 do
    type("<Tab>")
    seen[#seen + 1] = shown()
  end
  check("readout: Tab on an empty line names each element in turn",
    table.concat(seen, ",") == "CHARACTER,TRANSITION,SCENE HEADING,SHOT,ACTION", table.concat(seen, ","))
  local walk = {}
  local function step(keys)
    type(keys)
    walk[#walk + 1] = shown()
  end
  step("INT. KITCHEN - DAY")
  step("<CR>")
  step("Steel walks in.")
  step("<CR><Tab>")
  step("STEEL")
  step("<Tab>")
  step("wryly)<CR>")
  step("So much for retirement.")
  step("<CR>")
  step("<CR><Tab><Tab>")
  step("CUT TO:<Esc>")
  check("readout: a scene typed through, each element named as the cursor reaches it",
    table.concat(walk, ",") == "SCENE HEADING,ACTION,ACTION,CHARACTER,CHARACTER,PARENTHETICAL,DIALOGUE,"
      .. "DIALOGUE,ACTION,TRANSITION,TRANSITION", table.concat(walk, ","))
  type("gg")
  check("readout: moving the cursor names the line it lands on", shown() == "SCENE HEADING", shown())
  vim.rpcrequest(chan, "nvim_command", "Platen screenplay off")
  check("readout: the name goes when the mode does", shown() == "", shown())
  vim.fn.jobstop(chan)
end

io.stdout:write(fails == 0 and "ALL PASS\n" or (fails .. " FAILED\n"))
if fails > 0 then os.exit(1) end
