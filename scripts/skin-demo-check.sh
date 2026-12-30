#!/bin/sh
# Single-leg status (documented R74, resurvey-10 item f): this contract has NO
# wasip1 leg because skin-demo writes BMP artifacts via std.sys.Fs.write and the
# wasip1 target libc lacks openat/unlinkat (the same blocker class as bt/ui, spec
# record); restructuring to an env-gated export would trade strict full-stdout
# byte-identity for a leg - a design call deferred to the user (resurvey-10 Q5).
# Headless contract check for the skin-demo showcase: builds once, runs the
# in-binary assertions (bind capture count, per-frame triangle draws, dual-run
# determinism, walk-cycle motion, IK reach against the orbiting target) and
# requires the three BMP frame artifacts to exist and differ pairwise.
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building skin.demo ..."
blood build skin.demo.main --dev -o "$WORK/skin-demo"

OUT=$("$WORK/skin-demo" "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[sd\] checks green" || { echo "FAIL: skin-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[sd\] bmp=written" || { echo "FAIL: BMP export missing"; exit 1; }
echo "$OUT" | grep -q "\[sd\] determinism=true" || { echo "FAIL: determinism check failed"; exit 1; }
for f in skin_f0.bmp skin_f8.bmp skin_f16.bmp; do
  test -s "$WORK/$f" || { echo "FAIL: $f missing"; exit 1; }
done
if cmp -s "$WORK/skin_f0.bmp" "$WORK/skin_f8.bmp"; then echo "FAIL: frames 0/8 identical"; exit 1; fi
if cmp -s "$WORK/skin_f8.bmp" "$WORK/skin_f16.bmp"; then echo "FAIL: frames 8/16 identical"; exit 1; fi

echo "skin-demo check: all phases green"
