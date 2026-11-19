#!/bin/zsh
# Renders the architecture diagram to 2x PNGs next to the SVGs.
# Needs a Chromium; set CHROME or install Playwright's headless shell.
set -e
cd "${0:A:h}/../.."
python3 Tools/diagram/architecture.py
CHROME=${CHROME:-$(ls -d ~/Library/Caches/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-mac-arm64/chrome-headless-shell 2>/dev/null | tail -1)}
for t in light dark; do
  "$CHROME" --hide-scrollbars --force-device-scale-factor=2 --window-size=1200,760 \
    --screenshot="$PWD/docs/images/architecture-$t.png" "file://$PWD/docs/images/architecture-$t.svg" 2>/dev/null
done
ls -la docs/images/architecture-*
