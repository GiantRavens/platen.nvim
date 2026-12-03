# Screenplay mode: design

Status: design, 2026-11-29. Built in `lua/platen/screenplay.lua`, proven by `tests/screenplay_spec.lua`.

## What it is

A screenwriter at a typewriter set five tab stops and typed. The page was the
format: the character name sat at one stop, dialogue at another, and Tab moved
the carriage between them. Screenplay mode does the same thing. On the
`screenplay` margins (1.5" left, 1" right, 60 columns of text), Tab and Enter
move between the screenplay elements, put the cursor at the right stop, and
wrap each element at its own width. The buffer holds plain spaced text, so the
screen, the printed PDF and the file all match.

## Elements, stops and widths

The columns are pica columns counted from the left margin, which sits 1.5"
from the paper edge. The inch figures are measured from the paper edge. These
are the common Final Draft and studio-format values; published sources differ
by a tenth of an inch here and there.

| Element       | Paper edge     | Indent | Width | Case  | Wraps at |
|---------------|----------------|-------:|------:|-------|---------:|
| Scene heading | 1.5"           | 0      | 60    | UPPER | 60       |
| Action        | 1.5"           | 0      | 60    | as typed | 60    |
| Shot          | 1.5"           | 0      | 60    | UPPER | 60       |
| Character     | 3.7"           | 22     | 38    | UPPER | none     |
| Parenthetical | 3.1" to 5.5"   | 16     | 24    | as typed | 40    |
| Dialogue      | 2.5" to 6.0"   | 10     | 35    | as typed | 45    |
| Transition    | ends at 7.5"   | flush right | —  | UPPER | none     |

The leading spaces on a line decide which element it is: 0 is scene heading,
action or shot, 10 is dialogue, 16 is parenthetical, 22 is character, and 40 or
more is a transition. A line at indent 0 is a scene heading when it starts with
`INT`, `EXT`, `EST`, `INT./EXT`, `INT/EXT` or `I/E` followed by a dot or a space
(the Fountain list). Otherwise it is a shot when Tab picked Shot for it, or
action when nothing did.

Since the indent is the element, nothing is stored beside the text. A file
reopened tomorrow has the same elements, and print needs no change, because it
already draws the spaces exactly.

## Typing

- **Case.** Scene headings, characters, shots and transitions are typed in
  uppercase as you go.
- **Wrapping.** Dialogue and parentheticals break at their right edge, and the
  next line starts at the same stop, the way Vim breaks text at `textwidth`
  with `autoindent` (decision 6 says how). Action and scene headings wrap softly at the margin like
  any other platen text.
- **Transitions.** A transition is typed at the 6.0" stop (indent 45). When
  you leave the line with Enter or Esc, it moves right so that it ends on the
  right margin: `CUT TO:` lands at indent 53, and the `FADE OUT.` that ends a
  script at 51. A transition longer than 20
  characters stops at indent 40 and runs past the margin, because a smaller
  indent would make it a character line.
- **Parentheticals.** Choosing Parenthetical types `(`. Enter closes it with
  `)` if you did not. A parenthetical that wraps hangs one column in (indent
  17), inside its `(`, as typed scripts do. In a Fountain file it does not
  wrap: it stays one line, so Fountain reads it whole (see Fountain below).
- **Clean lines.** Leaving insert mode on a line of nothing but spaces empties
  it, because Fountain does not count a line of spaces as blank. Text pasted
  into an uppercase element is uppercased when you leave insert mode.
- **Tab in text.** Tab inside text inserts spaces (the mode sets
  `expandtab`). Spaces move a line to another stop: an action line indented
  by two Tabs (16 spaces) becomes a parenthetical. That is the cost of
  decision 1.

## The page

The page meets the studio checklist: Courier 12 (10 characters and 6 lines
an inch), 1.5" left margin, 1" right and top, and 55 lines a page.
- **Bottom margin.** It is 5 rows, about 0.83". At 6 lines an inch, a 1"
  bottom would leave 54 lines, so this gives up a sixth of an inch to keep 55.
- **Page numbers.** `:PlatenPrint` puts `2.`, `3.`, and so on at the top right
  of every page from the second. They end on the right margin, half an inch
  from the top edge. Page 1 has no number. The number is added while the PDF
  is written. It never goes into the buffer or the file, and the screen shows
  the page in the machine readout, as before.
- **Page breaks.** `:PlatenPrint` breaks pages the studio way:
  - A character name, or a name with a parenthetical under it, never ends a
    page without its dialogue. The speech moves to the next page.
  - A scene heading never ends a page without its first action line.
  - Dialogue that crosses a page ends with `(MORE)` at the character stop.
    The next page resumes with `NAME (CONT'D)` (keeping any extension, as in
    `BRICK (V.O.) (CONT'D)`) and then the rest of the speech. The break goes
    after a full sentence when one is on the page, and never right after a
    parenthetical.
  - A page after the first never starts on a blank line.

  Like the page numbers, this happens only in the PDF. The buffer and the file
  stay exactly as typed, and the on-screen sheet still turns at line 55.

## Enter: end the element and go to the next

| From          | Enter goes to | Blank line before the next? |
|---------------|---------------|:---:|
| Scene heading | Action        | yes |
| Action        | Action        | yes |
| Shot          | Action        | yes |
| Character     | Dialogue      | no  |
| Parenthetical | Dialogue      | no  |
| Dialogue      | Action        | yes |
| Transition    | Scene heading | yes |

These are Final Draft's default "next element" rules. Enter on an empty line
of any element other than Action turns it into an empty Action line, which is
the way out of dialogue. Enter on an empty Action line adds a blank line, as
usual. Enter in the middle of a line splits it, as usual. To start a new
speaker after dialogue, press Enter and then Tab.

## Tab: change the element of the line you are on

- **Tab on an empty line** cycles through the elements: Action, Character,
  Transition, Scene heading, Shot, then Action again. **Shift-Tab** cycles the
  other way. Empty means nothing but spaces, so Tab re-indents the line to the
  next stop.
- **Tab at the end of a Character name** starts a Parenthetical on the next
  line (`STEEL` Tab gives `(`).
- **Tab on an empty Dialogue line** turns it into a Parenthetical, and Tab on
  an empty Parenthetical (just `(`) turns it back into Dialogue.
- **Tab inside text** that is none of the above inserts a Tab as usual.
- **The readout names the element.** The machine readout below the ruler
  starts with the element of the cursor's line, by its script name (SCENE
  HEADING, ACTION, SHOT, CHARACTER, PARENTHETICAL, DIALOGUE, TRANSITION), in
  the pointer's gold. It is read from the indent like everything else, so it
  follows Tab round the cycle and is right on a file reopened tomorrow. It is
  on the readout row, not a row of its own, because on a short screen the
  machine body is one row.

The usual case, from the end of an action paragraph:

```
Enter Tab   STEEL   Enter   So much for retirement!   Enter
            ^character      ^dialogue                 ^action
```

## Fountain

Fountain ignores leading spaces in every element except Action, so the spaced
typescript is a valid `.fountain` file as it is. The blank-line rules in the
Enter table are Fountain's rules:

- A character line has a blank line before it and none after it.
- Dialogue and parentheticals follow the character line directly. A dialogue
  line broken at 45 columns is still dialogue, because Fountain allows manual
  line breaks inside dialogue.
- A scene heading has blank lines around it and starts with `INT`, `EXT` and
  the like. A line typed after picking Scene heading or Shot with Tab, without
  `INT` and the like (`KITCHEN`, `CLOSE ON THE PHONE`), is uppercase and flush
  left. Fountain reads it as action, and so does the mode once the file is
  reopened, because the pick is not saved. It prints the same either way.
  Start it with `INT`, `EXT` and the like, or Fountain's `.`, to make it a
  scene heading in the file.
- Leaving dialogue for action with Enter on an empty line puts a blank line
  first, so Fountain does not read the action as more of the speech.
- A parenthetical is a line wrapped in `(` and `)`. If it breaks across lines,
  Fountain reads the lines after the break as dialogue. So in a Fountain
  buffer (a `.fountain` name or the `fountain` filetype) a parenthetical never
  hard-wraps. A long one stays one line and runs past the 5.5" edge toward the
  margin. In any other buffer it wraps at 40 and hangs at 17, typewriter
  style. Screenplay style keeps parentheticals short either way.
- A transition must be uppercase, have blank lines around it, and end in
  `TO:`. Other transitions, such as `FADE OUT.` or `FADE IN:`, still sit flush
  right. Fountain reads them as action, but it keeps their leading spaces, so
  they print in the same place.

On a `.fountain` buffer, screenplay mode turns on by itself when the carriage
rolls in: `:Platen` sets the screenplay margins. On any other buffer,
`:Platen screenplay` turns it on and off.

## Decisions

1. **The indent is the element** (2026-11-29). There is no hidden per-line
   state. The reasons: it is how the typewriter worked, it survives saving and
   reopening, print needs no change, and Fountain reads the result. The cost:
   an action line that starts with ten spaces will be taken as dialogue. That
   is rare in a screenplay, and Fountain's `!` exists for it.
2. **Hard breaks in dialogue, soft wrap in action** (2026-11-29). Dialogue has
   to break at 45 inside a 60-column window, which soft wrap cannot do. Action
   already wraps at the margin, and leaving it soft keeps it easy to edit.
3. **The keys are mapped only in screenplay mode** (2026-11-29). Tab, Shift-Tab
   and Enter are buffer-local insert-mode maps that exist only while the mode
   is on. The mode also sets `textwidth` (1), `formatexpr`, `autoindent`,
   `formatoptions`, `expandtab`, `shiftwidth` (1), `softtabstop` (0) and
   `indentexpr`, and
   turning it off puts every one back. When rolling in a `.fountain` buffer
   turns the mode on, rolling out turns it off and puts the margins back.
   `:Platen screenplay off` puts back the margins that were set before the
   mode came on.
4. **Tab and Enter answer with keys, not edits** (2026-11-30). They are `expr`
   maps that return what a typist would press: `<CR>`, `0<C-d>` to clear the
   indent, spaces to the stop, `<C-t>` (one column, with `shiftwidth` 1) to
   move a transition flush right. The insert is then plain typed text, so `.`,
   macros and fast typing replay it exactly. The first version edited the
   buffer from Lua, and `.` replayed garbage.
5. **Page numbers and page breaks are print steps** (2026-11-30, the captain:
   "we can make page numbering a post output step"). `:PlatenPrint` adds the
   numbers, (MORE) and (CONT'D), and moves the breaks. None of that is
   written into the buffer or the `.fountain` file, which Fountain tools
   paginate for themselves. `(MORE)` sits at the character stop (3.7"), which
   is where Final Draft and the Hollywood Standard put it.
6. **The right edge is `formatexpr`, not `textwidth`** (2026-12-01).
   `textwidth` is one number for the whole buffer, and each element has its
   own edge. The first version changed `textwidth` as the cursor moved, from
   `CursorMovedI` and `InsertCharPre`. Nothing runs between the keys of a `.`
   replay except what Neovim evaluates for each character, and Neovim 0.13
   stopped running `InsertCharPre` there, so a replay that went from a
   character line into dialogue never wrapped. `formatexpr` is asked at every
   typed character, in a replay too, on every version. So the mode holds
   `textwidth` at 1, which makes Neovim ask every time, and
   `platen.screenplay.format` breaks the line when the element under the
   cursor is full: the word being typed moves down to the same stop, or to
   indent 17 inside a parenthetical. Text that is pasted is not broken, as
   before. `gq` does nothing in screenplay mode.
