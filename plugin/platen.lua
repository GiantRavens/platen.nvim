if vim.g.loaded_platen then
  return
end
vim.g.loaded_platen = true

-- :Platen                       toggle
-- :Platen on | off
-- :Platen margins screenplay    preset (letter, screenplay, wide)
-- :Platen margins 15 10 [6 6]   left right [top bottom], in pica
-- :Platen spacing 2             line spacing lever: 1, 1.5, 2, 2.5, 3
-- :Platen screenplay [on|off]   tab stops and Tab/Enter element flow
vim.api.nvim_create_user_command("Platen", function(args)
  local p = require("platen")
  local a = args.fargs
  local sub = a[1]
  if sub == nil then
    p.toggle()
  elseif sub == "on" then
    p.enable()
  elseif sub == "off" then
    p.disable()
  elseif sub == "margins" then
    if #a == 2 and not tonumber(a[2]) then
      p.set_margins(a[2])
    elseif #a >= 3 then
      p.set_margins(vim.tbl_map(tonumber, vim.list_slice(a, 2)))
    else
      p.set_margins(nil)
    end
  elseif sub == "spacing" then
    p.set_spacing(a[2])
  elseif sub == "screenplay" then
    p.screenplay(a[2] == "on" or (a[2] ~= "off" and nil))
  else
    vim.notify("platen: :Platen [on|off|margins ...|spacing N|screenplay [on|off]]", vim.log.levels.ERROR)
  end
end, {
  nargs = "*",
  complete = function(_, line)
    local words = vim.split(line, "%s+", { trimempty = true })
    local n = #words + (line:match("%s$") and 1 or 0)
    if n <= 2 then
      return { "on", "off", "margins", "spacing", "screenplay" }
    elseif words[2] == "margins" then
      return vim.tbl_keys(require("platen").presets)
    elseif words[2] == "screenplay" then
      return { "on", "off" }
    elseif words[2] == "spacing" then
      return { "1", "1.5", "2", "2.5", "3" }
    end
    return {}
  end,
  desc = "Typewriter: toggle, or set margins / line spacing",
})

vim.api.nvim_create_user_command("PlatenPrint", function(args)
  require("platen").print(args.args, args.bang)
end, {
  nargs = "?",
  bang = true,
  complete = "file",
  desc = "Print the buffer as letter-size pica pages to PDF (! opens it)",
})
