#!/bin/sh
# capwin.sh <process-name> <out.png>
# Captures ONLY the target app's front window (not the whole screen):
# reads its bounds via System Events, then `screencapture -R x,y,w,h`.
set -eu
PROC="$1"
OUT="$2"
BOUNDS=$(osascript -e "tell application \"System Events\" to tell process \"$PROC\" to get position of window 1 & {size of window 1}" 2>/dev/null || true)
if [ -z "$BOUNDS" ]; then
    echo "no window for process '$PROC'" >&2
    exit 1
fi
# BOUNDS looks like: "x, y, w, h"
X=$(echo "$BOUNDS" | cut -d, -f1 | tr -d ' ')
Y=$(echo "$BOUNDS" | cut -d, -f2 | tr -d ' ')
W=$(echo "$BOUNDS" | cut -d, -f3 | tr -d ' ')
H=$(echo "$BOUNDS" | cut -d, -f4 | tr -d ' ')
# Bring the target window to front so -R doesn't capture overlapping windows.
osascript -e "tell application \"System Events\" to set frontmost of process \"$PROC\" to true" 2>/dev/null || true
sleep 0.6
screencapture -o -R"${X},${Y},${W},${H}" "$OUT"
echo "captured $PROC window ${X},${Y} ${W}x${H} -> $OUT"