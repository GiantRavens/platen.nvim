-- Screenplay page breaks, read back from the printed PDF.
--   nvim --headless -u NONE -l tests/pages_spec.lua
local root = vim.fn.getcwd()
local fails = 0
local function check(label, ok, detail)
  if not ok then fails = fails + 1 end
  io.stdout:write(("%s %s%s\n"):format(ok and "ok  " or "FAIL", label, (not ok and detail) and ("  (" .. detail .. ")") or ""))
end

local chan = vim.fn.jobstart({ "nvim", "--embed", "--headless", "-n", "-u", "NONE", "--cmd", "set rtp^=" .. root }, { rpc = true })
local function lua(code, ...) return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... }) end
lua("vim.o.columns, vim.o.lines = 200, 40; vim.cmd.runtime('plugin/platen.lua')")

local C, P, D = string.rep(" ", 22), string.rep(" ", 16), string.rep(" ", 10) -- character, paren, dialogue stops
local MORE, PATH = C .. "(MORE)", vim.fn.tempname() .. ".pdf"

local function filler(n)
  local t = {}
  for i = 1, n do t[i] = "Filler " .. i .. "." end
  return t
end
local function join(...)
  local out = {}
  for _, t in ipairs({ ... }) do vim.list_extend(out, type(t) == "table" and t or { t }) end
  return out
end

-- Print `lines` on `margins`; return the PDF's pages as lists of row strings.
local function printed(lines, margins)
  lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", lines)
  vim.rpcrequest(chan, "nvim_command", "Platen margins " .. (margins or "screenplay"))
  lua("require('platen').print(...)", PATH)
  local f = assert(io.open(PATH, "rb")); local pdf = f:read("a"); f:close()
  local pages = {}
  for body in pdf:gmatch("stream\n(.-)\nendstream") do
    local rows = {}
    for s in body:gmatch("%((.-)%) Tj T%*") do
      rows[#rows + 1] = (s:gsub("\\([()\\])", "%1"))
    end
    pages[#pages + 1] = rows
  end
  return pages
end
local function last_text(rows)
  for i = #rows, 1, -1 do if vim.trim(rows[i]) ~= "" then return rows[i], i end end
end
local function show(rows, from)
  local out = {}
  for i = math.max(1, from or (#rows - 4)), #rows do out[#out + 1] = "|" .. rows[i] .. "|" end
  return "\n" .. table.concat(out, "\n")
end

-- 1. A character name never ends a page without its dialogue.
do
  local pages = printed(join(filler(53), "", C .. "STEEL", D .. "Hello there.", D .. "How are you?"))
  local last = last_text(pages[1])
  check("character on row 55: page 1 ends on the action, not the name", last == "Filler 53.", show(pages[1]))
  check("character on row 55: page 2 opens with the name and its dialogue",
    pages[2][1] == C .. "STEEL" and pages[2][2] == D .. "Hello there.", show(pages[2], 1))

  pages = printed(join(filler(52), "", C .. "STEEL", P .. "(quietly)", D .. "Hello there."))
  check("name and parenthetical at the foot move together to page 2",
    last_text(pages[1]) == "Filler 52." and pages[2][1] == C .. "STEEL" and pages[2][2] == P .. "(quietly)",
    show(pages[1]) .. show(pages[2], 1))
end

-- 2. A scene heading never ends a page without its first action line.
do
  local pages = printed(join(filler(53), "", "INT. HOUSE - DAY", "", "Rain on the windows."))
  check("heading on row 55: page 1 ends on the action before it", last_text(pages[1]) == "Filler 53.", show(pages[1]))
  check("heading on row 55: page 2 opens with the heading, then its action",
    pages[2][1] == "INT. HOUSE - DAY" and pages[2][3] == "Rain on the windows.", show(pages[2], 1))

  pages = printed(join(filler(52), "", "EXT. POOL - NIGHT", "", "Steel dives."))
  check("heading on row 54 with only a blank under it: moves to page 2",
    last_text(pages[1]) == "Filler 52." and pages[2][1] == "EXT. POOL - NIGHT", show(pages[1]) .. show(pages[2], 1))
end

-- 3. Dialogue across a page: (MORE) at the foot, NAME (CONT'D) at the head.
local speech = { "One sentence ends here.", "And this line runs on and", "ends here.", "Another starts and",
  "keeps going", "until here.", "Last bit.", "Done." }
local function dialogue(t) return vim.tbl_map(function(s) return D .. s end, t) end
local function said(pages) -- every dialogue row, in order, across pages
  local out = {}
  for _, rows in ipairs(pages) do
    for _, r in ipairs(rows) do if r:sub(1, 10) == D and r:sub(11, 11) ~= " " then out[#out + 1] = vim.trim(r) end end
  end
  return out
end
do
  local buf = join(filler(49), "", C .. "STEEL", dialogue(speech))
  local pages = printed(buf)
  local last, at = last_text(pages[1])
  check("speech across the foot: page 1 ends with (MORE) at the character stop", last == MORE, show(pages[1]))
  check("(MORE) comes after a full sentence", last == MORE and pages[1][at - 1] == D .. "ends here.", show(pages[1]))
  check("page 1 stays within 55 rows", #pages[1] <= 55, tostring(#pages[1]))
  check("page 2 opens with STEEL (CONT'D), then the rest of the speech",
    pages[2][1] == C .. "STEEL (CONT'D)" and pages[2][2] == D .. "Another starts and", show(pages[2], 1))
  check("no dialogue lost or repeated across the break", table.concat(said(pages), "|") == table.concat(speech, "|"),
    table.concat(said(pages), "|"))

  local runon = { "no stop here", "nor here", "still going", "and going", "and on", "and on again", "the end" }
  pages = printed(join(filler(49), "", C .. "BRICK (V.O.)", dialogue(runon)))
  check("no sentence end: (MORE) takes row 55, the row it displaced goes over",
    last_text(pages[1]) == MORE and #pages[1] == 55 and pages[1][54] == D .. "still going"
    and pages[2][2] == D .. "and going", show(pages[1]) .. show(pages[2], 1))
  check("CONT'D keeps the extension: BRICK (V.O.) (CONT'D)", pages[2][1] == C .. "BRICK (V.O.) (CONT'D)",
    show(pages[2], 1))

  pages = printed(join(filler(49), "", C .. "STEEL", D .. "Short.", P .. "(beat)", dialogue({ "More words",
    "after the beat", "and more", "and more" })))
  local foot, fat = last_text(pages[1])
  check("a parenthetical never sits right above (MORE)", foot == MORE and not pages[1][fat - 1]:match("^%s+%("),
    show(pages[1]))

  -- a speech of 130 rows crosses two breaks and still comes out whole
  local long = {}
  for i = 1, 130 do long[i] = "Word " .. i .. (i % 5 == 0 and "." or "") end
  pages = printed(join(C .. "STEEL", dialogue(long)))
  local mores = 0
  for p = 1, #pages - 1 do if last_text(pages[p]) == MORE then mores = mores + 1 end end
  check(("a 130-row speech: %d pages, (MORE) at every break, nothing lost"):format(#pages),
    #pages == 3 and mores == 2 and table.concat(said(pages), "|") == table.concat(long, "|"),
    #pages .. " pages, " .. mores .. " MOREs")
  check("every continued page opens with CONT'D",
    pages[2][1] == C .. "STEEL (CONT'D)" and pages[3][1] == C .. "STEEL (CONT'D)")

  -- the buffer is never touched
  local before = join(filler(49), "", C .. "STEEL", dialogue(speech))
  printed(before)
  check("printing leaves the buffer as typed", table.concat(lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"),
    "\n") == table.concat(before, "\n"))

  -- letter margins: the plain every-54-rows chunking, no (MORE)
  pages = printed(buf, "letter")
  local any = false
  for _, rows in ipairs(pages) do for _, r in ipairs(rows) do any = any or r == MORE end end
  check("letter margins: no (MORE), page 1 is exactly the first 54 rows",
    not any and #pages[1] == 54 and pages[1][54] == buf[54], show(pages[1]))
end

-- 3b. Regressions from review: each was a real wrong page in the first version.
do
  local pages = printed(join(filler(52), "", C .. "BOB", dialogue({ "First line runs on", "and on.", "Done." })))
  check("name plus one dialogue row at the foot: the speech moves whole to page 2",
    last_text(pages[1]) == "Filler 52." and pages[2][1] == C .. "BOB", show(pages[1]) .. show(pages[2], 1))

  local body = {}
  for k = 1, 53 do body[k] = "Line " .. k end
  pages = printed(join(C .. "BOB", dialogue(body), P .. "(beat)", dialogue({ "More words.", "End." })))
  check("speech from the page top, parenthetical on row 55: (MORE), then CONT'D over the (beat)",
    last_text(pages[1]) == MORE and pages[2][1] == C .. "BOB (CONT'D)" and pages[2][2] == P .. "(beat)",
    show(pages[1]) .. show(pages[2], 1))

  local name = "A VERY LONG CHARACTER NAME THAT REALLY WRAPS (V.O.)"
  pages = printed(join(filler(40), "", C .. name, dialogue(body)))
  check("a name that wraps: CONT'D carries all of it", pages[2][1] == C .. name .. " (CONT'D)", show(pages[2], 1))

  pages = printed(join(filler(49), "", C .. "BOB (cont'd)", dialogue(speech)))
  check("a typed (cont'd) in any case is not doubled", pages[2][1] == C .. "BOB (CONT'D)", show(pages[2], 1))

  local heads = filler(45)
  for _, h in ipairs({ "A", "B", "C", "D", "E" }) do vim.list_extend(heads, { "", "INT. " .. h .. " - DAY" }) end
  pages = printed(join(heads, "", "Stuff."))
  check("five headings in a row at the foot: none left behind", last_text(pages[1]) == "Filler 45.",
    show(pages[1]))
end

-- 4. The page number still prints on page 2 when the breaks move.
do
  printed(join(filler(53), "", C .. "STEEL", D .. "Hello there."))
  local f = assert(io.open(PATH, "rb")); local pdf = f:read("a"); f:close()
  local streams = {}
  for body in pdf:gmatch("stream\n(.-)\nendstream") do streams[#streams + 1] = body end
  check("page 2 still carries its number", streams[2] and streams[2]:find("%(2%.%) Tj ET") ~= nil)
end

-- 5. Rule fuzz: 400 seeded random screenplays (headings, action, speeches with
-- parentheticals, wrapped names, transitions) on page lengths 19 to 55, every
-- page checked against every rule. Catches the class, not one instance.
do
  local bad = lua([[
    local sp = require("platen.screenplay")
    local C, P, D = string.rep(" ", 22), string.rep(" ", 16), string.rep(" ", 10)
    math.randomseed(1701)
    local function gen()
      local rows, meta, line = {}, {}, 0
      local function add(text, el, same_line)
        if not same_line then line = line + 1 end
        rows[#rows + 1] = text
        meta[#rows] = { el = el, line = line }
      end
      for _ = 1, math.random(6, 40) do
        local r = math.random()
        if r < 0.15 then
          add("INT. ROOM " .. #rows .. " - DAY", "scene"); add("", "action")
        elseif r < 0.45 then
          local n = math.random(1, 4)
          for k = 1, n do add("Act " .. #rows .. (k == n and "." or ""), "action", k > 1) end
          add("", "action")
        elseif r < 0.5 then
          add(string.rep(" ", 53) .. "CUT TO:", "transition"); add("", "action")
        else
          if math.random() < 0.1 then
            add(C .. "A NAME LONG ENOUGH TO", "character"); add(C .. "WRAP (V.O.)", "character", true)
          else
            add(C .. "BOB", "character")
          end
          if math.random() < 0.3 then add(P .. "(quietly)", "paren") end
          for k = 1, math.random(1, 70) do
            if math.random() < 0.05 then add(P .. "(beat)", "paren") end
            add(D .. "Word " .. #rows .. (math.random() < 0.3 and "." or ""), "dialogue")
          end
          add("", "action")
        end
      end
      return rows, meta
    end
    local MORE = C .. "(MORE)"
    for trial = 1, 400 do
      local rows, meta = gen()
      local rpp = math.random(19, 55)
      local pages = sp.paginate(rows, meta, rpp)
      local function fail(msg, p) return ("trial %d rpp %d page %d: %s"):format(trial, rpp, p, msg) end
      local kept = {}
      for p, page in ipairs(pages) do
        if #page > rpp then return fail("over " .. rpp .. " rows", p) end
        for _, r in ipairs(page) do
          if r ~= MORE and not r:match("%(CONT'D%)$") and vim.trim(r) ~= "" then kept[#kept + 1] = r end
        end
        if p < #pages then
          local last
          for k = #page, 1, -1 do if vim.trim(page[k]) ~= "" then last = k break end end
          local t = page[last]
          local nxt = pages[p + 1][1]
          if t == MORE then
            if not page[last - 1]:match("^" .. D .. "%S") then return fail("(MORE) not after dialogue", p) end
            if not nxt:match("%(CONT'D%)$") then return fail("(MORE) without CONT'D next", p) end
          else
            if t:match("^%u%u%u%. ") then return fail("ends on a scene heading: " .. t, p) end
            if t:match("^" .. C .. "%S") then return fail("ends on a character: " .. t, p) end
            if t:match("^" .. P .. "%(") then return fail("ends on a parenthetical", p) end
            if t:match("^" .. D .. "%S") and (nxt:match("^" .. D .. "%S") or nxt:match("^" .. P .. "%(")) then
              return fail("dialogue crosses without (MORE)", p)
            end
          end
        end
      end
      local want = {}
      for _, r in ipairs(rows) do if vim.trim(r) ~= "" then want[#want + 1] = r end end
      if table.concat(kept, "\n") ~= table.concat(want, "\n") then return fail("rows lost, repeated or reordered", 0) end
    end
    return nil ]])
  check("rule fuzz: 400 random screenplays, every page obeys every rule, nothing lost", bad == vim.NIL or bad == nil,
    tostring(bad))
end

os.remove(PATH)
vim.fn.jobstop(chan)
io.stdout:write(fails == 0 and "ALL PASS\n" or (fails .. " FAILED\n"))
if fails > 0 then os.exit(1) end
