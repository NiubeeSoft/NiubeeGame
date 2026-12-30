#!/bin/sh
# Headless contract check for the rng-demo: the first legitimate consumer
# proving GameSave v4 bit-exact fidelity end to end in a live game loop.
# Builds once (native + wasip1 dual) and requires the in-binary contract -
# mid-run capture bit equality across the JSON text round trip, element-wise
# fingerprint series identity FA == FB across the save seam with an RNG-driven
# input policy, fold identity at N, the zero-state normalization pin, and a
# double-run workload identity. The demo is timing-free (no clock use), so it
# must stay runnable under wasip1 exactly like natively. Exits non-zero on
# mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building rng.demo ..."
blood build rng.demo.main --dev -o "$WORK/rng-demo"

OUT=$("$WORK/rng-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[rngdemo\] checks green" || { echo "FAIL: rng-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[rngdemo\] cap_tick=120 rng_bit_equal=1" || { echo "FAIL: capture rng_state not bit-equal across the save seam"; exit 1; }
echo "$OUT" | grep -q "\[rngdemo\] resume fa_eq_fb=1 fold_eq=1" || { echo "FAIL: resume series/fold identity broken"; exit 1; }
echo "$OUT" | grep -q "\[rngdemo\] zero_norm=1" || { echo "FAIL: zero-state normalization pin broken"; exit 1; }
echo "$OUT" | grep -q "\[rngdemo\] dual=true" || { echo "FAIL: scenario double-run identity failed"; exit 1; }
# Round 67 item A1': the v3 migration phase joins the green gate (R59 had it
# informational-only; the first gated run verified mig=1 passes today).
echo "$OUT" | grep -q "\[rngdemo\] mig=1" || { echo "FAIL: v3 migration phase did not verify"; exit 1; }

echo "building rng.demo (wasm32-wasip1) ..."
blood build rng.demo.main --target wasm32-wasip1 -o "$WORK/rng.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/rng.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[rngdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[rngdemo\] cap_tick=120 rng_bit_equal=1" || { echo "FAIL: wasip1 capture contract broken"; exit 1; }
echo "$WOUT" | grep -q "\[rngdemo\] resume fa_eq_fb=1 fold_eq=1" || { echo "FAIL: wasip1 resume contract broken"; exit 1; }
echo "$WOUT" | grep -q "\[rngdemo\] zero_norm=1" || { echo "FAIL: wasip1 zero-norm pin broken"; exit 1; }
echo "$WOUT" | grep -q "\[rngdemo\] mig=1" || { echo "FAIL: wasip1 v3 migration phase did not verify"; exit 1; }

echo "rng-demo check: native + wasip1 all green"