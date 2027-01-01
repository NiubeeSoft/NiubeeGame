#!/bin/sh
# LOCAL-ONLY hardware contract check for the audio-coreaudio-demo: the
# HOST-COMPLETION arc 1 wave W2 Layer-3 consumer proof (r212 design spec
# section 5 Layer 3 + section 6 W2). NOT wired into CI on purpose: CI has no
# macOS runner (ubuntu+windows only), so this runs on a macOS box with an
# output device and its hardware evidence is reported as such - the AUDIBILITY
# line is printed by the demo itself and is a HUMAN-EARS check, never claimed
# as automated. Exits non-zero on any mismatch.
#
# What the demo pins programmatically:
#   - null-parity: identical push-side counters (frames_pushed, overruns) for
#     the same sub-capacity schedule through "null" and "coreaudio";
#   - the real-device 10 s window: frames_played advancing (mid < end, floor),
#     underruns DELTA == 0 over the window, overruns == 0, device_sr == 48000,
#     every push fully accepted.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building audio.coreaudio.demo ..."
blood build audio.coreaudio.demo.main --dev -o "$WORK/audio-coreaudio-demo"

# The binary links libwgpu_native via @rpath; reuse the with-wgpu.sh search
# path injection so the check runs wherever the vendor lib exists.
OUT=$(./scripts/with-wgpu.sh "$WORK/audio-coreaudio-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[audca\] checks green" || { echo "FAIL: audio-coreaudio-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[audca\] parity=1 " || { echo "FAIL: audio-coreaudio-demo parity flag broken"; exit 1; }
echo "$OUT" | grep -q "\[audca\] dev=1 sr=1 adv=1 win=1" || { echo "FAIL: audio-coreaudio-demo stage flags broken"; exit 1; }
# The detail line carries the greppable consumption summary (played_mid <
# played_end with the substantial floor, zero window underruns).
echo "$OUT" | grep -q "\[audca\] detail played_mid=[0-9]\+ played_end=[0-9]\+ startup_underruns=[0-9]\+ underruns_window=0" || { echo "FAIL: audio-coreaudio-demo detail line broken"; exit 1; }
# The honest manual-audibility marker must always be present.
echo "$OUT" | grep -q "\[audca\] AUDIBILITY=MANUAL" || { echo "FAIL: audio-coreaudio-demo missing MANUAL-audibility marker"; exit 1; }

echo "audio-coreaudio-demo check: green (LOCAL macOS hardware; audibility is a human-ears check)"