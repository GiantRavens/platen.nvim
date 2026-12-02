#!/bin/bash
# ci/test.sh: every check platen.nvim has, in one script. The Makefile, the git
# hooks, GitHub Actions and the clean-Mac VM all run this file (ci/README.md).
#
#   Tier 1  the specs, the help tags, lint. Needs only nvim. Seconds.
#   Tier 2  a stranger's install: a throwaway Neovim config with lazy.nvim and
#           the README snippet, then the first commands a new user runs.
#           Needs git and the network (it clones lazy.nvim).
#
# PLATEN_TEST_TIERS=1 runs Tier 1 only. Each check says PASS, FAIL or UNV
# (could not be verified here: neither a pass nor a failure). Exit 1 on any FAIL.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
fails=0; unverified=0
hr(){ echo "------------------------------------------------------------"; }
pass(){ echo "PASS  $*"; }
fail(){ echo "FAIL  $*"; fails=$((fails+1)); }
unv(){  echo "UNV   $*"; unverified=$((unverified+1)); }
finish(){ hr; echo "SUMMARY fails=$fails unverified=$unverified"; [ "$fails" -eq 0 ]; exit $?; }

echo "== platen.nvim tests =="
command -v nvim >/dev/null 2>&1 || { fail "nvim is not on PATH"; finish; }
echo "$(nvim --version | head -1) on $(uname -sm)"

# ---------- Tier 1 ----------
hr; echo "Tier 1: specs, help tags, lint"
for t in paper pages screenplay fountain screen edit; do
  out="$(nvim --headless -u NONE -l "tests/${t}_spec.lua" 2>&1)"; rc=$?
  n="$(echo "$out" | grep -c '^ok ')"
  if echo "$out" | grep -q '^UNV'; then
    unv "tests/${t}_spec.lua: $(echo "$out" | sed -n 's/^UNV *//p' | head -1)"
  elif [ $rc -eq 0 ] && echo "$out" | grep -q '^ALL PASS$'; then
    pass "tests/${t}_spec.lua: $n checks"
  else
    fail "tests/${t}_spec.lua: exit $rc, $n ok"
    echo "$out" | grep -v '^ok ' | sed 's/^/      /'
  fi
done

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cp -R doc "$tmp/doc"; rm -f "$tmp/doc/tags"
out="$(nvim --headless -u NONE "+helptags $tmp/doc" +qa 2>&1)"
if [ -z "$out" ] && grep -q '^platen-screenplay' "$tmp/doc/tags" 2>/dev/null; then
  pass "help tags build clean: $(wc -l < "$tmp/doc/tags" | tr -d ' ') tags, none duplicated"
else
  fail "help tags: $out"
fi

if command -v luacheck >/dev/null 2>&1; then
  if out="$(luacheck --no-color -q lua plugin tests ci 2>&1)"; then
    pass "luacheck: $(echo "$out" | tail -1)"
  else
    fail "luacheck"; echo "$out" | sed 's/^/      /'
  fi
else
  unv "luacheck is not installed (brew install luacheck); GitHub Actions runs it"
fi

# ---------- Tier 2 ----------
hr; echo "Tier 2: a stranger's install"
if [ "${PLATEN_TEST_TIERS:-all}" = "1" ]; then
  echo "SKIP  Tier 2 not requested (PLATEN_TEST_TIERS=1)"; finish
fi
command -v git >/dev/null 2>&1 || { fail "git is not on PATH; lazy.nvim needs it"; finish; }

# A Neovim that has never seen this user: its own config, data, state, cache.
export XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/data" XDG_STATE_HOME="$tmp/state" XDG_CACHE_HOME="$tmp/cache"
export NVIM_APPNAME=platen-smoke PLATEN_SMOKE_DIR="$tmp/work"
mkdir -p "$XDG_CONFIG_HOME/$NVIM_APPNAME" "$PLATEN_SMOKE_DIR"

# The tree under test as a git repository, so lazy.nvim clones it the way it
# clones from GitHub (the VM's copy of the project has no .git).
src="$tmp/platen.nvim"
mkdir -p "$src" && tar -cf - --exclude .git --exclude .claude --exclude tasks --exclude .punchlist --exclude doc/tags . | tar -xf - -C "$src"
( cd "$src" && git init -q -b main && git add -A \
  && git -c user.name=ci -c user.email=ci@localhost commit -q -m "tree under test" ) || { fail "could not make a git repository of the tree"; finish; }

lazy="$XDG_DATA_HOME/$NVIM_APPNAME/lazy/lazy.nvim"
if ! out="$(git clone -q --filter=blob:none --branch=stable https://github.com/folke/lazy.nvim.git "$lazy" 2>&1)"; then
  unv "could not clone lazy.nvim (no network?): $(echo "$out" | tail -1)"; finish
fi

# init.lua: the README's snippet, word for word, pointed at the tree under test.
snippet="$(awk '/^```lua$/{f=1;next} /^```$/{f=0} f' README.md)"
echo "$snippet" | grep -q '"GiantRavens/platen.nvim"' || { fail "README has no lazy.nvim snippet naming GiantRavens/platen.nvim"; finish; }
cat > "$XDG_CONFIG_HOME/$NVIM_APPNAME/init.lua" <<LUA
vim.opt.rtp:prepend("$lazy")
local spec = $snippet
spec.url = "file://$src"
require("lazy").setup({ spec }, { install = { missing = true }, checker = { enabled = false }, change_detection = { enabled = false } })
LUA

out="$(nvim --headless "+Lazy! sync" +qa 2>&1)"; rc=$?
[ $rc -eq 0 ] || { fail "Lazy sync: exit $rc"; echo "$out" | tail -5 | sed 's/^/      /'; }
nvim --headless "+luafile $ROOT/ci/smoke.lua" >"$tmp/smoke.out" 2>&1; rc=$?
res="$PLATEN_SMOKE_DIR/results"
if grep -q '^SMOKE ' "$res" 2>/dev/null; then
  grep -E '^(PASS|FAIL)  ' "$res"
  nf="$(grep -c '^FAIL  ' "$res")"; fails=$((fails+nf))
else
  fail "the smoke run did not finish (exit $rc)"; tail -8 "$tmp/smoke.out" | sed 's/^/      /'
fi
finish
