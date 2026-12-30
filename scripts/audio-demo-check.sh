#!/bin/sh
# Headless contract check for the audio-demo: the first legitimate consumer
# proving the audio_comp graph end to end in a deterministic scripted live
# loop - doppler factor vs separation speed, attenuation monotone-in-distance
# with exact silence beyond max_dist, fade landing exactly on target at the
# predicted tick, whole-period and region loop wraps inside the live loop,
# sa_bands structural pins on RENDERED frames (exact-zero silence, energy
# concentrating near the injected frequency), seek/progress bookkeeping across
# a loop boundary, the rev_*/comp_* graph surface with exact dyadic pins, and
# a double-run identity expressed as TWO DISTINCT top-level run functions.
# The demo is timing-free (no clock use; audio_comp is clock-free by
# construction - aud_step takes the caller's dt), so it must stay runnable
# under wasip1 exactly like natively. Builds once (native + wasip1 dual) and
# requires the in-binary contract; exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building audio.demo ..."
blood build audio.demo.main --dev -o "$WORK/audio-demo"

OUT=$("$WORK/audio-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[audemo\] checks green" || { echo "FAIL: audio-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[audemo\] doppler=1 atten=1 fade=1 loop=1 bands=1 seek=1 aud=1 dual=true" || { echo "FAIL: audio-demo stage flags broken"; exit 1; }

echo "building audio.demo (wasm32-wasip1) ..."
blood build audio.demo.main --target wasm32-wasip1 -o "$WORK/audio.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/audio.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[audemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[audemo\] doppler=1 atten=1 fade=1 loop=1 bands=1 seek=1 aud=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "audio-demo check: native + wasip1 all green"