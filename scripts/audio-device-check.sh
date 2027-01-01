#!/bin/sh
# Headless contract check for the audio-device-demo: the HOST-COMPLETION arc 1
# wave W1 Layer-2 consumer proof (r212 design spec section 5). Closes the
# evidence chain "kernel renders X -> device receives X" with zero hardware:
# builds an AudioWorld with synth streams, renders frames with aud_render_frame
# (the SOLE advancer, D6), pushes each frame through the NiubeeAudio device
# contract (null backend), reads the null capture back element-wise against the
# rendered frames, and pins every diagnostic counter + the fail-closed
# lifecycle refusals. Two distinct top-level run functions must agree
# element-wise (R52 double-run identity) and on the sanctioned mod-1e9+7 fold.
#
# NATIVE-ONLY by construction: niubee.host has NO wasip1 link (spec section
# 2.5.4 - wasip1 has no native audio path, ever), so unlike audio-demo-check
# this script has no wasip1 leg; the web-lane upgrade is W5. The null backend
# keeps the whole check GPU-free at the audio layer (audio_common.c is wgpu-
# free per D8), though the host package as a whole still links wgpu-native.
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building audio.device.demo ..."
blood build audio.device.demo.main --dev -o "$WORK/audio-device-demo"

# The binary links libwgpu_native via @rpath; reuse the with-wgpu.sh search
# path injection so the check runs wherever the vendor lib exists.
OUT=$(./scripts/with-wgpu.sh "$WORK/audio-device-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[auddev\] checks green" || { echo "FAIL: audio-device-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[auddev\] life=1 dev=1 cap=1 ctr=1 nz=1 dual=1" || { echo "FAIL: audio-device-demo stage flags broken"; exit 1; }
# The detail line carries the greppable fold summary (sanctioned %1e9+7
# element-wise fold of the CAPTURE, identical across both twin runs).
echo "$OUT" | grep -q "\[auddev\] detail obs_len=7 fold_a=[0-9]\+ fold_b=[0-9]\+ pushed_total=24000" || { echo "FAIL: audio-device-demo detail line broken"; exit 1; }
# Double-run identity is structural: fold_a MUST equal fold_b (element-wise
# observation series already compared in-binary; the fold is the greppable
# witness of it).
FA=$(echo "$OUT" | sed -n 's/.*fold_a=\([0-9]*\).*/\1/p' | head -1)
FB=$(echo "$OUT" | sed -n 's/.*fold_b=\([0-9]*\).*/\1/p' | head -1)
[ -n "$FA" ] && [ "$FA" = "$FB" ] || { echo "FAIL: fold_a != fold_b ($FA vs $FB)"; exit 1; }

echo "audio-device-demo check: green (native; no wasip1 leg by construction)"