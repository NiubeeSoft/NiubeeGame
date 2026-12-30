#!/bin/sh
# Headless contract check for the loco-demo: the first legitimate consumer of
# runtime/locomotion.blood's AnimController debounce state machine (gap re-
# survey 6 N-5 / §13.4 registry; win-demo/main.blood:216-221 drives enemy anims
# with raw add_anim/set_ent_anim and no debounce) - a scripted kinematic
# sequence pins the per-tick state sequence element-wise against a hand-
# computed array, the hysteresis band pin (speed alternating above/below the
# run threshold must NOT flip the committed state over K=20 ticks, plus a
# sustained-change negative control), the exact transition commit ticks against
# the hand-computed schedule, and the composed state -> anim-index mapping onto
# the live ecs anim path (add_anim / set_ent_anim / World.anims / anim_tick at
# TICK_DT) - all deterministic with a double-run identity. No wall clock, no
# std.perf, so it must stay runnable under wasip1 exactly like natively.
# Builds once (native + wasip1 dual) and requires the in-binary contract;
# exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building loco.demo ..."
blood build loco.demo.main --dev -o "$WORK/loco-demo"

OUT=$("$WORK/loco-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[locodemo\] checks green" || { echo "FAIL: loco-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[locodemo\] seq=1 hyst=1 trans=1 anim=1 dual=true" || { echo "FAIL: loco-demo stage flags broken"; exit 1; }

echo "building loco.demo (wasm32-wasip1) ..."
blood build loco.demo.main --target wasm32-wasip1 -o "$WORK/loco.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/loco.wasm")
# Byte-identity leg (quat-demo precedent, N-4 re-survey 6): the wasip1 run
# must be byte-identical to the native one, not merely structurally similar;
# a lane-divergent float format or extra diagnostic line fails loudly here.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[locodemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[locodemo\] seq=1 hyst=1 trans=1 anim=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "loco-demo check: native + wasip1 all green"