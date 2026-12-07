#!/bin/sh
# Installs Hermetic from this repo: the app (with Hammerspoon bundled inside) and the engine config,
# symlinked from this repo so edits apply on reload.
set -e
REPO="$(cd "$(dirname "$0")" && pwd)"

mkdir -p ~/.hammerspoon
for f in init.lua hermetic; do
  if [ -e ~/.hammerspoon/$f ] && [ ! -L ~/.hammerspoon/$f ]; then
    mv ~/.hammerspoon/$f ~/.hammerspoon/$f.backup-$(date +%Y%m%d-%H%M%S)
    echo "Backed up existing ~/.hammerspoon/$f"
  fi
  ln -sfn "$REPO/hammerspoon/$f" ~/.hammerspoon/$f
done

# macOS native drag-to-edge snapping
defaults write com.apple.WindowManager EnableTilingByEdgeDrag -bool true
defaults write com.apple.WindowManager EnableTopTilingByEdgeDrag -bool true
defaults write com.apple.WindowManager EnableTiledWindowMargins -bool true

# Native settings app (needs Xcode Command Line Tools: xcode-select --install)
if command -v swiftc >/dev/null; then
  "$REPO/app/build.sh" install
else
  echo "Skipping Hermetic.app: install the Xcode Command Line Tools, then run app/build.sh install"
fi

open -a Hermetic
echo
echo "Done. Grant Hammerspoon Accessibility and Screen Recording (Hermetic > Permissions shows what's missing)."
