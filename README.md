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
- `Ctrl-d` and `Ctrl-u` roll half the visible sheet, `Ctrl-f` and `Ctrl-b` a whole page, and the mouse wheel three rows.
- A selection (`v`, `V`, `Ctrl-v`) is shaded on the rows above the strike line too.

## Screenplays

`:Platen screenplay` sets the stops a screenwriter set: scene heading, action,
character, parenthetical, dialogue, transition. Tab picks the element, Enter
ends it and moves to the next, and each one lands at its stop, in its case, at
its width. The file is plain spaced text, which is valid
[Fountain](https://fountain.io), and a `.fountain` file turns the mode on by
itself. `:PlatenPrint` breaks the pages the studio way, with page numbers,
`(MORE)` and `(CONT'D)`.

| To type | Press |
|---|---|
| Scene heading | type `int. kitchen - night` on an empty line |
| Action | nothing: it is where Enter leaves you |
| Character | Tab on an empty line, then the name |
| Dialogue | Enter after the name |
| Parenthetical | Tab after the name, or Tab on an empty dialogue line |
| Transition | Tab twice on an empty line; Enter or Esc sends it flush right |
| Shot | Tab four times on an empty line |

The readout below the ruler names the element you are on (`ACTION`,
`CHARACTER`, `DIALOGUE` and so on), so as Tab goes round you can see where
it is. Tab on an empty line goes round action, character, transition, scene heading,
shot; Shift-Tab goes back. Enter on an empty line drops out to action. So a
line of dialogue, from the end of an action paragraph, is:

```
Enter  Tab  steel  Enter  So much for retirement!  Enter
```

and the page reads:

```
INT. KITCHEN - NIGHT

Steel enters, phone to his ear.

                      STEEL
                (starting the engine)
          So much for retirement!

                                                     CUT TO:
```

`:help platen` has the rest.

## Tests

`make test` runs the specs in about half a minute. `ci/README.md` has the rest: a
stranger's install, a clean-Mac virtual machine before each push, and Neovim
0.10 through nightly on GitHub.

## Sound

A typewriter you cannot hear is only half a typewriter. On a Mac, pair this
with [klonk](https://github.com/GiantRavens/klonk), which plays mechanical
keystroke sounds as you type, and the illusion is complete.

## License

MIT
