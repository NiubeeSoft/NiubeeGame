#!/bin/sh
# Single-leg status (documented R74, resurvey-10 item f): this contract has NO
# wasip1 leg because reload-demo uses std.sys.Fs.stat as its core mechanism and
# the wasip1 target libc lacks lstat/fstatat (hard-blocked like bt/ui, not
# restructurable without changing what the demo proves).
# Headless contract check for the reload-demo director: sequences valid / malformed /
# valid fixture writes around separate demo runs and asserts the SWAPPED / REFUSED /
# QUIET event contract end-to-end (build once, three runs, greppable event lines).
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building reload.demo ..."
blood build reload.demo.main --dev -o "$WORK/reload-demo"

V1='{"version":1,"deadzones":[],"recs":[{"action":0,"kind":0,"code":8,"dir":0.0,"mods":0}]}'
V3='{"version":1,"deadzones":[],"recs":[{"action":0,"kind":0,"code":16,"dir":0.0,"mods":0}]}'
BAD='{broken'

# Phase 1: valid fixtures -> every asset registers and swaps.
for f in map-a map-b map-c; do printf '%s' "$V1" > "$WORK/$f.json"; done
OUT=$("$WORK/reload-demo" once "$WORK")
echo "$OUT"
for a in 1 2 3; do
  echo "$OUT" | grep -q "\[rd\] asset=$a event=SWAPPED" || { echo "FAIL: phase1 expected SWAPPED for asset $a"; exit 1; }
done

# Phase 2: malformed overwrite -> fresh tracker sees changed stamps, loads refuse.
for f in map-a map-b map-c; do printf '%s' "$BAD" > "$WORK/$f.json"; done
OUT=$("$WORK/reload-demo" once "$WORK")
echo "$OUT"
for a in 1 2 3; do
  echo "$OUT" | grep -q "\[rd\] asset=$a event=REFUSED" || { echo "FAIL: phase2 expected REFUSED for asset $a"; exit 1; }
done

# Phase 3: valid v2 fixtures -> swap on the first pass, quiet on the unchanged second.
for f in map-a map-b map-c; do printf '%s' "$V3" > "$WORK/$f.json"; done
OUT=$("$WORK/reload-demo" twice "$WORK")
echo "$OUT"
for a in 1 2 3; do
  echo "$OUT" | grep -q "\[rd\] asset=$a event=SWAPPED" || { echo "FAIL: phase3 expected SWAPPED for asset $a"; exit 1; }
  echo "$OUT" | grep -q "\[rd\] asset=$a event=QUIET" || { echo "FAIL: phase3 expected QUIET for asset $a"; exit 1; }
done

echo "reload-demo check: all phases green"
