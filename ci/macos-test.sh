#!/bin/bash
# ci/macos-test.sh: what macfactory-gate runs inside a clean-Mac VM before a
# push (ci/macfactory.conf). A new Mac has no Neovim, so this fetches the
# current stable release from neovim/neovim, as a new user would get it, and
# then runs ci/test.sh, both tiers.
set -uo pipefail
cd "$(dirname "$0")/.."
if ! command -v nvim >/dev/null 2>&1; then
  arch="$(uname -m)"; [ "$arch" = "arm64" ] || arch="x86_64"
  url="https://github.com/neovim/neovim/releases/download/stable/nvim-macos-$arch.tar.gz"
  echo "== fetching Neovim stable: $url"
  mkdir -p /tmp/nvim-stable
  curl -fsSL "$url" | tar -xz -C /tmp/nvim-stable --strip-components 1 || { echo "FAIL  could not fetch Neovim"; exit 1; }
  export PATH="/tmp/nvim-stable/bin:$PATH"
fi
exec ci/test.sh
