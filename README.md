# platen.nvim

For about a century, words were made one strike at a time. A key fell, a
hammer met the ribbon, and a letter appeared on the paper, always in the same
place. It was the paper that moved. When a line was done, a bell rang, and you
sent the carriage home.

platen.nvim is a small, fun plugin that brings that machine back to Neovim.
The cursor stays still and the page slides under it. A pica scale runs beneath
the line you are typing, with margin stops marked in red. Your words sit on a
letter-size sheet, and when you print, they land on paper exactly as they
looked on screen.

It is the same text editor underneath. It just feels like a typewriter.

```
                 Tell me, Muse, of the man of many ways, who was driven far
                 journeys, after he had sacked Troy's sacred citadel. Many were
                 they whose cities he saw█
       0''''|''''10'''|''''20'''|''''30'''|''''40'''|''''50'''|''''60'''|''''70'''▾''''80
                          page 1    line 3 of 54    col 25 of 65
```

## Install

Neovim 0.10 or later. With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "GiantRavens/platen.nvim",
  cmd = { "Platen", "PlatenPrint" },
  keys = { { "<leader>t", "<cmd>Platen<CR>", desc = "typewriter" } },
  opts = {},
}
```

## Use

- `:Platen` rolls in a sheet. Run it again to roll it out.
- `:Platen margins screenplay` or `:Platen spacing 2` changes the stops and the line spacing.
- `:PlatenPrint` writes letter-size PDF pages of what you typed.

`:help platen` has the rest.

## Sound

A typewriter you cannot hear is only half a typewriter. On a Mac, pair this
with [klonk](https://github.com/GiantRavens/klonk), which plays mechanical
keystroke sounds as you type, and the illusion is complete.

## License

MIT
