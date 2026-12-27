#!/bin/sh
# Build (if needed) and serve the NiubeeGame WASM web game for local + phone
# testing. Prints the localhost URL and the LAN IP URL - open the LAN one in a
# phone browser on the same Wi-Fi network to play with touch controls.
#
# Usage: sh scripts/play-web.sh [port]
# Stop with Ctrl-C.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WEB="$ROOT/experiments/wasm-web"
PORT="${1:-8080}"

# Build the wasm module if it isn't present yet.
if [ ! -f "$WEB/web.wasm" ]; then
    echo "web.wasm not found - building ..."
    sh "$ROOT/scripts/build-web.sh" >/dev/null
fi

# Best-effort LAN IP detection (macOS ipconfig, then Linux ip). Falls back to a
# placeholder the user can fill in.
LAN=""
for iface in en0 en1 wlan0 eth0; do
    ip=$(ipconfig getifaddr "$iface" 2>/dev/null || true)
    if [ -z "$ip" ]; then
        ip=$(ip -4 addr show "$iface" 2>/dev/null | sed -n 's/.*inet \([0-9.]*\).*/\1/p' | head -1)
    fi
    if [ -n "$ip" ]; then LAN="$ip"; break; fi
done
[ -z "$LAN" ] && LAN="<your-machine-ip>"

echo ""
echo "  NiubeeGame web demo - WASM software renderer"
echo ""
echo "    desktop:  http://localhost:$PORT/"
echo "    phone:    http://$LAN:$PORT/    (same Wi-Fi network; use touch buttons)"
echo ""
echo "  serving $WEB on port $PORT - press Ctrl-C to stop"
echo ""
cd "$WEB" && exec python3 -m http.server "$PORT"