#!/bin/bash
# Builds Talky, copies it to /Applications, sets up ~/.config/talky and launches it.
# Add the Anthropic API key in Settings. Talky keeps it in the Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${TALKY_CONFIG_DIR:-$HOME/.config/talky}"

./scripts/build-app.sh

pkill -x Talky 2>/dev/null || true
rm -rf /Applications/Talky.app
cp -R build/Talky.app /Applications/Talky.app

mkdir -p "$CONFIG/models"

open /Applications/Talky.app
echo "Talky is running. Look for the waveform icon in the menu bar."
