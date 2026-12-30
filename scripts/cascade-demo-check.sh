#!/bin/sh
# Headless contract check for the cascade-demo: the first legitimate consumer
# proving the cascaded-shadow-map kernel (runtime/shadow_cascade.blood) end to
# end - one scene with TWO cascades rendered through the pure-CPU lane
# (unshadowed vs cascade-composited), with the in-binary pins following the
# shadow-demo precedent: a near-region pixel routed to cascade 0 AND strictly
# darker element-wise than its unshadowed counterpart, a far-region pixel
# routed to cascade 1 AND strictly darker, a lit-region pixel and the sky
# corner byte-identical between the two frames (occ == 1 never touches), the
# texel-density difference pin (the SAME world-space step projects to a
# strictly larger footprint in the near cascade than in the far one), split
# distances hand-checked (exact endpoints, hybrid midpoint within tolerance),
# and double-run identity over every output buffer (element-wise, never a
# folded hash). No wall clock, no std.perf, Stdio-only main signature, so it
# must stay runnable under wasip1 exactly like natively. Builds once (native +
# wasip1 dual) and requires the in-binary contract plus recorded native/wasip1
# byte-identity; exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building cascade.demo ..."
blood build cascade.demo.main --dev -o "$WORK/cascade-demo"

OUT=$("$WORK/cascade-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[cascadedemo\] checks green" || { echo "FAIL: cascade-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[cascadedemo\] split=1 near=1 far=1 density=1 lit=1 dual=true" || { echo "FAIL: cascade-demo stage flags broken"; exit 1; }

echo "building cascade.demo (wasm32-wasip1) ..."
blood build cascade.demo.main --target wasm32-wasip1 -o "$WORK/cascade.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/cascade.wasm")
# Byte-identity enforcement (quat-demo N-4 / shadow-demo precedent): the wasip1
# run must be byte-identical to the native one, not merely structurally
# similar; a lane-divergent float format or extra diagnostic line fails loudly
# here.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[cascadedemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[cascadedemo\] split=1 near=1 far=1 density=1 lit=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "cascade-demo check: native + wasip1 all green"