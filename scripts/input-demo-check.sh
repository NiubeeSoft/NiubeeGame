#!/bin/sh
# Headless contract check for the input-demo: the first legitimate consumer
# proving the input subsystem kernels end to end in a live scenario - the
# ia_rebind runtime action layer with fire ordering, InputMap deadzone axis
# mapping, gp_apply profile semantics (deadzone/gain/inversion/clamp), the
# gamepad profile save/load round trip with continued-sample behavioral
# identity, and touch_to_pad zone equivalence against the documented v1
# layout, and the iev event queue/dispatch kernel (translate edge tables,
# FIFO drain order, fail-closed overflow refusal) - all over synthetic
# inputs with a double-run identity. No real hardware, no wall clock, no
# std.perf, so it must stay runnable under wasip1 exactly like natively.
# Builds once (native + wasip1 dual) and requires the in-binary contract;
# exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building input.demo ..."
blood build input.demo.main --dev -o "$WORK/input-demo"

OUT=$("$WORK/input-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[inp\] checks green" || { echo "FAIL: input-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[inp\] rebind=1 fire_order=1 axis=1 gp=1 profile_rt=1 touch=1 iev=1 imp=1 dual=true" || { echo "FAIL: input-demo stage flags broken"; exit 1; }

echo "building input.demo (wasm32-wasip1) ..."
blood build input.demo.main --target wasm32-wasip1 -o "$WORK/input.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/input.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[inp\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[inp\] rebind=1 fire_order=1 axis=1 gp=1 profile_rt=1 touch=1 iev=1 imp=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "input-demo check: native + wasip1 all green"
