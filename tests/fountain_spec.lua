-- Fountain conformance by a real parser: a scene typed key by key in screenplay
-- mode, saved as .fountain, converted to FDX by screenplain
-- (github.com/vilcans/screenplain), and each element compared with what was
-- typed. tests/screenplay_spec.lua checks the same rules against a checker
-- written from the spec; this asks a parser somebody else wrote.
--   nvim --headless -u NONE -l tests/fountain_spec.lua
-- Without screenplain on PATH it says UNV and exits 0, unless
-- PLATEN_REQUIRE_FOUNTAIN=1 (CI), where a missing parser is a failure.
if vim.fn.executable("screenplain") == 0 then
  if vim.env.PLATEN_REQUIRE_FOUNTAIN == "1" then
    io.stdout:write("FAIL screenplain is not on PATH and PLATEN_REQUIRE_FOUNTAIN=1\n1 FAILED\n")
    os.exit(1)
  end
  io.stdout:write("UNV  screenplain is not on PATH (uv tool install screenplain, or pipx); no parser has read the scene\n")
  os.exit(0)
end

local root = vim.fn.getcwd()
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local src, fdx = dir .. "/scene.fountain", dir .. "/scene.fdx"

local chan = vim.fn.jobstart({ "nvim", "--embed", "--headless", "-n", "-u", "NONE", "--cmd", "set rtp^=" .. root }, { rpc = true })
local function lua(code, ...) return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... }) end
lua("vim.o.columns, vim.o.lines = 200, 40; vim.cmd.runtime('plugin/platen.lua')")
lua("vim.api.nvim_buf_set_name(0, ...)", src)
local function type(s)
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

local action = "Steel enters, phone to his ear. He looks at the clock on the wall, then at the door, "
  .. "then back at the clock again."
local speech = "They are coming out of the woodwork, everybody we ever put away, "
  .. "and every one of them wants a piece of us."

lua("require('platen').enable()") -- a .fountain buffer: screenplay margins and mode
type("i")
type("int. kitchen - night<CR>")
type(action .. "<CR>")
type("<Tab>steel<Tab>starting the engine<CR>")
type(speech .. "<CR>")
type("<Tab>brick (v.o.)<CR>")
type("So much for retirement!<CR>")
type("He hangs up.<CR>")
type("<Tab><Tab>cut to:<CR>")
type("ext. pool - day<CR>")
type("Brick floats.<CR>")
type("<Tab><Tab>fade out.<Esc>")
vim.rpcrequest(chan, "nvim_command", "write!")
vim.fn.jobstop(chan)

local r = vim.system({ "screenplain", "--format", "fdx", src, fdx }, { text = true }):wait()
local fails = 0
local function check(label, ok, detail)
  if not ok then fails = fails + 1 end
  io.stdout:write(("%s %s%s\n"):format(ok and "ok  " or "FAIL", label, (not ok and detail) and ("  (" .. detail .. ")") or ""))
end
check("screenplain converts the typed scene to FDX", r.code == 0 and vim.fn.filereadable(fdx) == 1,
  (r.stderr or "") .. (r.stdout or ""))

-- FDX: <Paragraph Type="Dialogue"><Text>...</Text>...</Paragraph>
local got = {}
if vim.fn.filereadable(fdx) == 1 then
  local xml = table.concat(vim.fn.readfile(fdx), "\n")
  for kind, body in xml:gmatch('<Paragraph[^>]-Type="([^"]+)"[^>]*>(.-)</Paragraph>') do
    local parts = {}
    for t in body:gmatch("<Text[^>]*>(.-)</Text>") do parts[#parts + 1] = t end
    local text = table.concat(parts, " "):gsub("&apos;", "'"):gsub("&quot;", '"'):gsub("&amp;", "&")
    text = vim.trim((text:gsub("%s+", " ")))
    local last = got[#got]
    if kind == "Dialogue" and last and last[1] == "Dialogue" then
      last[2] = last[2] .. " " .. text -- screenplain writes a paragraph for each line of a speech
    else
      got[#got + 1] = { kind, text }
    end
  end
end

-- FADE OUT. is flush right on the page but does not end in TO:, so Fountain
-- reads it as action; doc/screenplay.md says so.
local want = {
  { "Scene Heading", "INT. KITCHEN - NIGHT" },
  { "Action", action },
  { "Character", "STEEL" },
  { "Parenthetical", "(starting the engine)" },
  { "Dialogue", speech },
  { "Character", "BRICK (V.O.)" },
  { "Dialogue", "So much for retirement!" },
  { "Action", "He hangs up." },
  { "Transition", "CUT TO:" },
  { "Scene Heading", "EXT. POOL - DAY" },
  { "Action", "Brick floats." },
  { "Action", "FADE OUT." },
}
local function show()
  local out = { "" }
  for _, g in ipairs(got) do out[#out + 1] = ("%-14s |%s|"):format(g[1], g[2]) end
  return table.concat(out, "\n")
end
check(("the parser finds %d elements"):format(#want), #got == #want, show())
for i, w in ipairs(want) do
  local g = got[i] or { "nothing", "" }
  check(("%-13s %s"):format(w[1], w[2]:sub(1, 40)), g[1] == w[1] and g[2] == w[2], ("read as %s |%s|"):format(g[1], g[2]))
end

io.stdout:write(fails == 0 and "ALL PASS\n" or (fails .. " FAILED\n"))
if fails > 0 then os.exit(1) end
