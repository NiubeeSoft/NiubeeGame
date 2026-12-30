#!/bin/sh
# Headless contract check for the stream-demo showcase: builds once and requires
# the in-binary streaming contract - bundle round-trip with element-wise tile
# equality, chunk residency driving PhyWorld statics through the tile bridge
# (cap interaction held), a grounded character walk inside the documented x
# band, double-run trajectory identity over the whole streamed scenario, and
# exact two-way static multiset equality against the all-resident reference.
# Structure gated, values printed; exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building stream.demo ..."
blood build stream.demo.main --dev -o "$WORK/stream-demo"

OUT=$("$WORK/stream-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[sd\] checks green" || { echo "FAIL: stream-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[sd\] bundle=roundtrip" || { echo "FAIL: bundle round-trip failed"; exit 1; }
echo "$OUT" | grep -q "tiles_ok=1" || { echo "FAIL: tilemap element-wise equality failed"; exit 1; }
echo "$OUT" | grep -q "cap_ok=1" || { echo "FAIL: residency cap invariant broken"; exit 1; }
echo "$OUT" | grep -q "grounded=1" || { echo "FAIL: character not grounded at end of walk"; exit 1; }
echo "$OUT" | grep -q "x_band=1" || { echo "FAIL: final position outside documented band"; exit 1; }
echo "$OUT" | grep -q "dual=true" || { echo "FAIL: streamed scenario double-run identity failed"; exit 1; }
echo "$OUT" | grep -q "multiset=1" || { echo "FAIL: static multiset equality failed"; exit 1; }

echo "stream-demo check: all phases green"