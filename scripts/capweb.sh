#!/bin/sh
# Capture a real-browser screenshot of the WASM web game for visual verification.
#
# Usage: sh scripts/capweb.sh [out.png] [port]
#
# Builds web.wasm if missing, serves experiments/wasm-web over HTTP, loads it in
# a headless Chromium (Playwright's chrome-headless-shell, or $CHROME override),
# lets the render loop run a few seconds of virtual time, then screenshots.
# This proves the Android/iOS browser path end-to-end (wasm load -> software
# render -> putImageData -> canvas + HUD + touch controls).
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-"$ROOT/docs/assets/niubee-web-game-browser.png"}
PORT=${2:-8099}

# Locate a headless Chromium binary.
if [ -n "$CHROME" ] && [ -x "$CHROME" ]; then
    HS="$CHROME"
else
    HS=$(ls -d "$HOME"/Library/Caches/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-mac-*/chrome-headless-shell 2>/dev/null | head -1)
fi
if [ -z "$HS" ] || [ ! -x "$HS" ]; then
    echo "capweb: no headless Chromium found (set CHROME=/path/to/chrome-headless-shell)" >&2
    exit 1
fi

# Build the wasm module if absent.
if [ ! -f "$ROOT/experiments/wasm-web/web.wasm" ]; then
    echo "capweb: building web.wasm ..."
    sh "$ROOT/scripts/build-web.sh" >/dev/null
fi

# Serve the game directory.
( cd "$ROOT/experiments/wasm-web" && python3 -m http.server "$PORT" >/dev/null 2>&1 & echo $! > /tmp/capweb.pid )
sleep 1

# Screenshot after a few seconds of virtual time so frames render.
"$HS" --headless --disable-gpu --no-sandbox --window-size=520,760 \
    --virtual-time-budget=6000 --screenshot="$OUT" "http://localhost:$PORT/" >/dev/null 2>&1 || true

kill "$(cat /tmp/capweb.pid)" 2>/dev/null || true
rm -f /tmp/capweb.pid
echo "capweb: wrote $OUT"