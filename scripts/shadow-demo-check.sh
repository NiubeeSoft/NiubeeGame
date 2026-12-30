#!/bin/sh
# Headless contract check for the shadow-demo: the first legitimate consumer
# proving the CPU shadow-map kernel (runtime/shadow_map.blood) end to end -
# one lit scene rendered three times through the pure-CPU lane (unshadowed vs
# v1 shadow-composited vs R2 PCF-composited), with the in-binary pins
# following the quat-demo precedent: a known shadow-region pixel strictly
# darker element-wise than its unshadowed counterpart, a known lit-region
# pixel and the sky corner byte-identical between the two frames, depth-pass
# near/far texel sanity, double-run identity over every output buffer
# (element-wise, never a folded hash), and the R2 flags: pcf=1 (a penumbra
# pixel strictly between lit and shadowed) and persp=1 (affine vs
# perspective-correct world-position disagreement pinned). No wall clock, no
# std.perf, Stdio-only main signature, so it must stay runnable under wasip1
# exactly like natively. Builds once (native + wasip1 dual) and requires the
# in-binary contract plus recorded native/wasip1 byte-identity; exits non-zero
# on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building shadow.demo ..."
blood build shadow.demo.main --dev -o "$WORK/shadow-demo"

OUT=$("$WORK/shadow-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[shadowdemo\] checks green" || { echo "FAIL: shadow-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[shadowdemo\] depth=1 sample=1 apply=1 pcf=1 persp=1 dual=true" || { echo "FAIL: shadow-demo stage flags broken"; exit 1; }

echo "building shadow.demo (wasm32-wasip1) ..."
blood build shadow.demo.main --target wasm32-wasip1 -o "$WORK/shadow.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/shadow.wasm")
# Byte-identity enforcement (quat-demo N-4 precedent): the wasip1 run must be
# byte-identical to the native one, not merely structurally similar; a
# lane-divergent float format or extra diagnostic line fails loudly here.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[shadowdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[shadowdemo\] depth=1 sample=1 apply=1 pcf=1 persp=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "shadow-demo check: native + wasip1 all green"
