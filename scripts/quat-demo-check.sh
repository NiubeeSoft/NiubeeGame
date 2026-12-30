#!/bin/sh
# Headless contract check for the quat-demo: the first legitimate consumer
# proving the three dead quaternion composition/interpolation ops end to end -
# quat_mul (composition against analytically chained single-axis rotations and
# a hand-computed image, plus the order-matters non-commutativity pin),
# quat_normalize (idempotence, unit norm on scaled input, identity fixpoint,
# and the documented zero-vector fail-closed-to-identity pin), quat_slerp
# (endpoint exactness, hand-computed 135-degree midpoint image, constant
# angular speed over 4 samples, and the documented no-clamp out-of-range-t
# extrapolation pins), and the integration-relevance stage driving the live
# basis_from_quat/camera-forward path with a yaw-over-pitch rotation chain -
# all over deterministic hand-computed expectations with a double-run
# identity. No wall clock, no std.perf, so it must stay runnable under wasip1
# exactly like natively. Builds once (native + wasip1 dual) and requires the
# in-binary contract; exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building quat.demo ..."
blood build quat.demo.main --dev -o "$WORK/quat-demo"

OUT=$("$WORK/quat-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[quatdemo\] checks green" || { echo "FAIL: quat-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[quatdemo\] mul=1 norm=1 slerp=1 cam=1 dual=true" || { echo "FAIL: quat-demo stage flags broken"; exit 1; }

echo "building quat.demo (wasm32-wasip1) ..."
blood build quat.demo.main --target wasm32-wasip1 -o "$WORK/quat.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/quat.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[quatdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[quatdemo\] mul=1 norm=1 slerp=1 cam=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "quat-demo check: native + wasip1 all green"