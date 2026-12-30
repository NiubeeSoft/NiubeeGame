#!/bin/sh
# Headless contract check for the stream-demo showcase: builds twice (native
# + wasip1 dual, rng-demo precedent) and requires the in-binary streaming
# contract - bundle round-trip with element-wise tile equality, chunk
# residency driving PhyWorld statics through the tile bridge (cap
# interaction held), a grounded character walk inside the documented x band,
# double-run trajectory identity over the whole streamed scenario, and exact
# two-way static multiset equality against the all-resident reference.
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

# wasip1 dual-build leg (rng-demo template): the streaming contract is
# timing-free and host-free - the demo source documents "no wall clock
# anywhere", the bundle round trip is in-memory JSON (no filesystem), and
# there is no argv use - so the no-arg run is byte-identical to the native
# one and the SAME stdout contract lines must hold under wasm32-wasip1 via
# the minimal WASI shim runner (scripts/run-wasm.js imports only fd_write +
# proc_exit).
echo "building stream.demo (wasm32-wasip1) ..."
blood build stream.demo.main --target wasm32-wasip1 -o "$WORK/stream.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/stream.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[sd\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[sd\] bundle=roundtrip" || { echo "FAIL: wasip1 bundle round-trip failed"; exit 1; }
echo "$WOUT" | grep -q "tiles_ok=1" || { echo "FAIL: wasip1 tilemap element-wise equality failed"; exit 1; }
echo "$WOUT" | grep -q "cap_ok=1" || { echo "FAIL: wasip1 residency cap invariant broken"; exit 1; }
echo "$WOUT" | grep -q "grounded=1" || { echo "FAIL: wasip1 character not grounded at end of walk"; exit 1; }
echo "$WOUT" | grep -q "x_band=1" || { echo "FAIL: wasip1 final position outside documented band"; exit 1; }
echo "$WOUT" | grep -q "dual=true" || { echo "FAIL: wasip1 streamed scenario double-run identity failed"; exit 1; }
echo "$WOUT" | grep -q "multiset=1" || { echo "FAIL: wasip1 static multiset equality failed"; exit 1; }

echo "stream-demo check: native + wasip1 all green"
