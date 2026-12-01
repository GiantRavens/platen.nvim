-- The stranger's first minutes, run inside the Neovim that ci/test.sh set up:
-- lazy.nvim, the README's install snippet, nothing else. PASS/FAIL lines go
-- to $PLATEN_SMOKE_DIR/results (Neovim's own messages share stdout and would
-- run into them); exits 1 if any check fails.
local dir = vim.env.PLATEN_SMOKE_DIR
local fails, results = 0, {}
local function check(label, ok, detail)
  if not ok then fails = fails + 1 end
  detail = (not ok and detail) and ("  (" .. tostring(detail):gsub("\n", " / ") .. ")") or ""
  results[#results + 1] = ("%s  %s%s"):format(ok and "PASS" or "FAIL", label, detail)
end
local function try(cmd) return pcall(vim.cmd, cmd) end

vim.o.columns, vim.o.lines = 200, 50
local plugin = require("lazy.core.config").plugins["platen.nvim"]
check("lazy.nvim installed platen.nvim from the README snippet", plugin and plugin._.installed)
check("it loads lazily: :Platen is defined, the module is not loaded yet",
  vim.fn.exists(":Platen") == 2 and package.loaded["platen"] == nil)
check("the README's <leader>t key is mapped", vim.fn.maparg("<leader>t", "n") ~= "")

vim.cmd.edit(dir .. "/scene.fountain")
local ok, err = try("Platen")
check(":Platen rolls a sheet in", ok, err)
local sp = require("platen.screenplay")
check("a .fountain file comes up in screenplay mode on the screenplay margins",
  sp.is_attached(0) and require("platen").config.margins == "screenplay")
vim.api.nvim_buf_set_lines(0, 0, -1, false, {
  "INT. KITCHEN - NIGHT", "", "Steel enters.", "", string.rep(" ", 22) .. "STEEL", string.rep(" ", 10) .. "So much for retirement!",
})
check("the indent is the element: scene, action, character, dialogue",
  sp.element(0, 1) == "scene" and sp.element(0, 3) == "action" and sp.element(0, 5) == "character" and sp.element(0, 6) == "dialogue")

local pdf = dir .. "/scene.pdf"
ok, err = try("PlatenPrint " .. vim.fn.fnameescape(pdf))
local f = io.open(pdf, "rb")
local bytes = f and f:read("*a") or ""
if f then f:close() end
check(":PlatenPrint writes a one-page PDF in Courier with the words on it",
  ok and bytes:sub(1, 8) == "%PDF-1.4" and bytes:find("/Count 1", 1, true) and bytes:find("/BaseFont /Courier", 1, true)
    and bytes:find("(INT. KITCHEN - NIGHT)", 1, true) and bytes:sub(-6) == "%%EOF\n", err)

ok, err = try("Platen off")
check(":Platen off rolls it out and puts the margins back",
  ok and require("platen").config.margins == "letter" and not sp.is_attached(0), err)

ok, err = try("help platen-screenplay")
check(":help platen-screenplay resolves (lazy built the help tags)", ok and vim.bo.filetype == "help", err)

ok, err = try("checkhealth platen")
vim.wait(5000, function() -- from Neovim 0.13 the report is written after the command returns
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("text block", 1, true) ~= nil
end)
local report = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
check(":checkhealth platen reports, with no errors",
  ok and report:find("text block", 1, true) and not report:find("ERROR", 1, true) and not report:find("No healthcheck found", 1, true),
  err or report)

results[#results + 1] = ("SMOKE %d failed"):format(fails)
vim.fn.writefile(results, dir .. "/results")
vim.cmd(fails > 0 and "cquit 1" or "qa!")
