# How platen.nvim is tested

Every check lives in one script, `ci/test.sh`. Each check reports one of three
results: it passes, it fails, or it could not be verified here, which is marked
UNV. An unverifiable check is neither a pass nor a failure. The script exits
with an error if any check fails, and only then.

The checks come in two tiers.

**Tier 1** needs only Neovim and takes about two minutes.

- `tests/paper_spec.lua`, `tests/pages_spec.lua` and `tests/screenplay_spec.lua`
  drive a child Neovim with real keystrokes and check the buffer, the stops
  and the printed pages.
- `tests/screen_spec.lua` checks what is painted. The specs above ask Neovim
  where the windows and the cursor are, and a row can be hidden under the
  sheet while all of those are right. This one runs Neovim as a terminal
  program on a pseudo-terminal, types, and after every key reads the rows at
  and above the strike line off the screen and compares them with the text.
- `tests/edit_spec.lua` does the same for edits anywhere in a document:
  Backspace and Delete across wraps and joins, `x`, `dd`, `J`, undo, put,
  page breaks, held keys, multibyte text, screenplay mode, and seeded random
  walks. Its oracle lays the buffer out on its own and reads the screen as
  Neovim left it, with no forced redraw. `PLATEN_CASE=text` runs only the
  cases whose name holds that text, `PLATEN_SEED=n` replays one random walk,
  and `PLATEN_INIT=path` runs the child Neovim on a real config.
- `tests/fountain_spec.lua` types a scene, saves it as `.fountain`, and has
  [screenplain](https://github.com/vilcans/screenplain), a Fountain parser
  somebody else wrote, say what each line is. Without screenplain it is UNV.
  Install it with `uv tool install screenplain` or `pipx install screenplain`.
  It is for testing only: platen never runs it while you write or print.
- The help tags build with no duplicates.
- `luacheck` finds nothing. Without luacheck it is UNV.

**Tier 2** is a stranger's install. It makes a Neovim that has never seen you
(its own config, data, state and cache folders), clones lazy.nvim, and installs
platen with the README's snippet, word for word. Then it does what a new user
does first: `:Platen` on a `.fountain` file, `:PlatenPrint`, `:Platen off`,
`:help platen-screenplay` and `:checkhealth platen`. It needs git and the
network. If the README snippet stops working, this is where it shows.

## Running it

| Command | What it runs |
|---|---|
| `make test` | Tier 1 |
| `make smoke` | both tiers |
| `make lint` | luacheck alone |
| `make hooks` | turns on the git hooks below, once per clone |

## The hooks

| Hook | What it runs | Where | How long |
|---|---|---|---|
| pre-commit | Tier 1 | on your machine, against your working files | about half a minute |
| pre-push | both tiers | in a fresh virtual Mac, against the exact commits being pushed | about two minutes |

The pre-push hook hands its work to `macfactory-gate`, from
[macfactory](https://github.com/GiantRavens/macfactory). It looks for it in
`$MACFACTORY_GATE`, then on your `PATH`, then in a `macfactory` folder next to
this repository. `ci/macfactory.conf` names the image,
`clean-mac-27.2-clt-iterm2`: a Mac that has finished Setup Assistant and has
Apple's Command Line Tools, so it has git, and nothing else. A new Mac has no
Neovim, so `ci/macos-test.sh` fetches the current stable release first, the
one a new user would get.

If the test fails, the push stops. On a machine that cannot run a virtual Mac
(not Apple silicon, no tart, the image not built), the hook says the test was
skipped and how to make it run, and lets the push go ahead; set
`MACFACTORY_REQUIRED=1` to stop such a push. To skip the hooks on purpose, use
`git commit --no-verify` or `git push --no-verify`.

## On GitHub

GitHub Actions (`.github/workflows/ci.yml`) runs `ci/test.sh`, both tiers, on
Linux with Neovim 0.10.4 (the oldest the README promises), stable and
nightly. It installs screenplain, and there a missing parser is a failure,
not UNV. A separate job runs luacheck. A nightly failure is reported but does
not fail the run.

There is no macOS job on GitHub. Its macOS runners are often short, and a job
they never start is cancelled, which failed the run with every test green.
macOS is tested by the clean-Mac gate in the pre-push hook, so a push from a
machine without that hook (a Linux box, the GitHub web editor) reaches GitHub
with no macOS test behind it.
