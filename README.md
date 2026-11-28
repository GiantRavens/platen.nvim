# platen.nvim

A typewriter for Neovim, on a letter-size page. The strike point stays fixed,
low on the screen; the sheet slides left under it as you type and snaps back
at the right margin. A pica scale with margin stops runs under the strike
line. What you type prints the way it looked: same rows, same page breaks.

```
                 Tell me, Muse, of the man of many ways, who was driven far
                 journeys, after he had sacked Troy's sacred citadel. Many were
                 they whose cities he saw█                                        <- strike line
       0''''|''''10'''|''''20'''|''''30'''|''''40'''|''''50'''|''''60'''|''''70'''▾''''80
                          page 1    line 3 of 54    col 25 of 65
```

## Use

Requires Neovim 0.10+. With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "GiantRavens/platen.nvim",
  cmd = { "Platen", "PlatenPrint" },
  keys = { { "<leader>t", "<cmd>Platen<CR>", desc = "toggle typewriter carriage" } },
  opts = {},
}
```

Then `nvim +Platen draft.md`, or `<leader>t`. `:help platen` has the reference.

| Command               | Does                                                   |
|-----------------------|--------------------------------------------------------|
| `:Platen [on\|off]`   | Toggle the typewriter                                  |
| `:Platen margins screenplay` | Margin preset: `letter`, `screenplay`, `wide`   |
| `:Platen margins 15 10 [6 6]` | Margin stops: left right [top bottom], in pica |
| `:Platen spacing 2`   | Line spacing lever: `1`, `1.5`, `2`, `2.5`, `3`        |
| `:PlatenPrint [file]` | Write letter-size PDF pages (default: `<name>.pdf`)    |
| `:PlatenPrint!`       | Same, then open the PDF                                |

Without a plugin manager:
`nvim -c "set rtp^=/path/to/platen.nvim | runtime plugin/platen.lua" -c Platen`.
Don't use `--cmd "set rtp^=..."` with lazy.nvim: `lazy.setup()` rebuilds the
runtimepath and drops it (`E492: Not an editor command: Platen`).

## The page model

Pica: 10 characters per inch, 6 lines per inch. US letter (8.5 x 11 in) is
**85 columns x 66 rows**, so one screen cell is one character position on
paper. Margin presets:

| Preset       | Margins (L, R, T, B)  | Text block |
|--------------|-----------------------|------------|
| `letter`     | 1", 1", 1", 1"        | 65 x 54    |
| `screenplay` | 1.5", 1", 1", ~0.8"   | 60 x 55    |
| `wide`       | 0.6", 0.6", 0.5", 0.5" | 73 x 60   |

Or pass `margins = { left = 12, right = 10, top = 6, bottom = 6 }` (columns, rows).
Margins and spacing can change mid-document; the page rewraps and the scale's
stops move. They apply to the whole document, as a print setting.

**Line spacing** works like the lever: typed row `j` of a page sits at line
`floor(j x spacing)` of the text block, so double spacing gives 27 typed lines
on a letter page and 1.5 alternates one and two blank half-steps on screen.
Print uses exact leading (`12pt x spacing`), so 1.5 is a true 18pt on paper.

The page window soft wraps (`wrap` + `linebreak`) at the text width.
`:PlatenPrint` doesn't re-wrap: it asks Neovim for each row's first character
(`nvim_win_text_height` in a hidden window of the same width), so print rows
are exactly screen rows. Courier 12pt advances 7.2pt per character, which is
10 cpi, and 12pt leading is 6 lpi. The PDF uses the built-in Courier font with
WinAnsi encoding: curly quotes, dashes and Latin-1 print; other scripts (Greek,
for example) print as `?`.

## Screen layout

- **Strike line** at `platen_row` (default 62% down) is the only live row, as
  on a typewriter. Mouse clicks are ignored while the carriage is up, so a
  stray click can't drop you out of it. Rows already typed are drawn on the sheet above it at the
  line spacing; `k` rolls the paper back to bring one to the strike line.
  Text below the cursor is "behind the machine". (The editing window actually
  starts at the top of the cursor's paragraph, under the sheet, so Neovim
  never scrolls part of a line and paints its `<<<` marker over the text.)
- **Current sheet only.** The page window starts at the current page's first
  row, so when a page fills you're looking at a fresh sheet with just its top
  margin showing above the strike line. Move up into an earlier page and that
  sheet comes back.
- **Scale** moves with the paper (it's on the carriage); numbered every 10
  pica, red `▾` margin stops, gold pointer at the strike column.
- **Machine** below shows page, line, and column.

Carriage travel is bounded, as on a real machine, because a sheet can't leave
the screen. Holding the strike column across a whole row needs about
`85 + 65 = 150` columns. Narrower, the sheet hits the screen edge (the
carriage stop) and the cursor travels the rest of the row.

## Options

| Option        | Default                        | Meaning                                   |
|---------------|--------------------------------|-------------------------------------------|
| `sheet`       | `{ width = 85, height = 66 }`  | Sheet in pica columns x rows              |
| `margins`     | `"letter"`                     | Preset name or `{ left, right, top, bottom }` |
| `strike`      | `0.5`                          | Strike column: fraction of width or column |
| `platen_row`  | `0.62`                         | Strike line: fraction of screen height    |
| `screen_rows` | `true`                         | `j`/`k` move by wrapped row while active  |

Colors are highlight groups (`PlatenDesk`, `PlatenPaper`, `PlatenScale`,
`PlatenScaleMajor`, `PlatenStop`, `PlatenPointer`, `PlatenMachine`), defined
with `default = true` so a colorscheme can override them.

## Tests

```sh
nvim --headless -u NONE -l tests/paper_spec.lua
```

Types real keystrokes into a child Neovim over RPC (scripted bursts suppress
`CursorMovedI`), checks the strike point on every key, the page turn, and
that print rows equal on-screen rows.

## Next

- Margin bell a few columns before the right stop
- Purist mode: backspace strikes through instead of deleting
- Key sounds
- Paper theme pairing for Ghostty and iTerm2
- Screenplay element indents (character, dialogue, parenthetical)
