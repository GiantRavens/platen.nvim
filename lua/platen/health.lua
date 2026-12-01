-- :checkhealth platen
local M = {}

function M.check()
  local h = vim.health
  local p = require("platen")
  h.start("platen")

  if vim.fn.has("nvim-0.10") == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error("Neovim 0.10 or later is required (nvim_win_text_height, hidden floats)")
  end

  local m = p.config.margins
  if type(m) == "string" and not p.presets[m] then
    h.error(("margins = %q is not a preset (%s); letter is used"):format(m, table.concat(vim.tbl_keys(p.presets), ", ")))
  end
  if not vim.tbl_contains(p.spacings, p.config.spacing) then
    h.error(("spacing = %s; use one of 1, 1.5, 2, 2.5, 3"):format(tostring(p.config.spacing)))
  end

  local g = p._geometry()
  local gutter = math.max(0, tonumber(p.config.gutter) or 0)
  -- geometry(): the strike column holds when G + L + TW - 1 <= W - SW - G + L
  local hold = g.SW + g.TW - 1 + 2 * gutter
  if g.W < g.SW then
    h.warn(("screen is %d columns; the sheet needs %d to show whole"):format(g.W, g.SW))
  elseif g.W < hold then
    h.info(("screen is %d columns; the strike column holds across a whole row from %d (the cursor travels the rest)")
      :format(g.W, hold))
  else
    h.ok(("screen is %d columns; the strike column holds across the row"):format(g.W))
  end
  h.ok(("text block %d x %d, %d typed rows per page at spacing %s"):format(g.TW, g.TH, g.RPP, tostring(g.sp)))
  h.info(":PlatenPrint writes the PDF itself (Courier, no external tools); :PlatenPrint! opens it with vim.ui.open")
end

return M
