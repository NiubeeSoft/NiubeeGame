#!/bin/sh
# Headless contract check for the postfx-demo: the first legitimate consumer
# proving the CPU post-FX chain kernel (runtime/post_fx.blood) end to end -
# one procedural scene rendered with plain rect fills, pushed through the
# documented fixed-order chain (grayscale -> invert -> vignette), with the
# in-binary pins following the shadow-demo/quat-demo precedent: a known
# gray-region pixel element-wise equal to its hand-computed expected bytes, a
# known inverted-region pixel element-wise equal to its hand-computed expected
# bytes, a corner pixel collapsed to zero and STRICTLY DARKER element-wise
# than its un-vignetted counterpart, and double-run identity over every
# output buffer (element-wise, never a folded hash). No wall clock, no
# std.perf, Stdio-only main signature, so it must stay runnable under wasip1
# exactly like natively. Builds once (native + wasip1 dual) and requires the
# in-binary contract plus recorded native/wasip1 byte-identity; exits non-zero
# on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building postfx.demo ..."
blood build postfx.demo.main --dev -o "$WORK/postfx-demo"

OUT=$("$WORK/postfx-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[postfxdemo\] checks green" || { echo "FAIL: postfx-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[postfxdemo\] gray=1 invert=1 vig=1 dual=true" || { echo "FAIL: postfx-demo stage flags broken"; exit 1; }

echo "building postfx.demo (wasm32-wasip1) ..."
blood build postfx.demo.main --target wasm32-wasip1 -o "$WORK/postfx.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/postfx.wasm")
# Byte-identity enforcement (quat-demo N-4 precedent): the wasip1 run must be
# byte-identical to the native one, not merely structurally similar; a
# lane-divergent float format or extra diagnostic line fails loudly here.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[postfxdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[postfxdemo\] gray=1 invert=1 vig=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "postfx-demo check: native + wasip1 all green"