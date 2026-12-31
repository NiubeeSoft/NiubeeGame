#!/bin/sh
# Arc C compute deepening demo check: builds + runs experiments/compute-demo
# (the GPU-compute consumer demo) on the native GPU hosts and verifies the
# witness contract:
#   - the fixed per-element transform kernel (out[i] = in[i]*2+1) runs through
#     ONE compute dispatch and reads back with EXACT per-element f32 oracles
#     (the binary prints greppable "compute-demo:" probe lines; the transform is
#     exact for integral inputs below 2^24, so no tolerance is needed);
#   - the caller-side COUNT CONTRACT holds: the end-to-end path delivers EXACTLY
#     n transformed values and the output tail [n, CD_OUT) keeps its pre-fill
#     sentinel (guard kept=56 for n=200, CD_OUT=256 - no extra value leaks past
#     the requested count; the GPU-side count guard is structural WGSL hygiene);
#   - determinism double-run identity holds element-wise (diff=0) AND the raw
#     LE-f32 artifact (/tmp/compute-demo-out.bin) is BYTE-IDENTICAL across two
#     independent process runs (artifact-level determinism);
#   - the distinct-input witness holds (in2[i]=3i+1 -> every element differs
#     from the first run's AND matches its own closed form: changed=200,
#     mismatches=0 - the kernel computes, it does not copy);
#   - the invalid-input fail-closed contract holds (undersized output /
#     oversized input refuse closed at the local gates);
#   - the INTEROP section (Arc C deepening part 2 - gap items 1+3: compute
#     output CONSUMED by the render lane) holds: the pre-lane view-render
#     refusal (U2 form), the FULL-FRAME exact pixel oracle (the bridge's BGRA
#     bytes == the transform output's LE f32 bits, A forced 255 - the P0 probe
#     proved the UNORM round-trip exact, so NO tolerance), the determinism
#     diff=0 + the interop artifact (/tmp/compute-demo-interop.bin) BYTE-
#     IDENTICAL across runs, the distinct-input frame witness (changed=4096 +
#     closed-form oracle), the MULTIPLE-DISPATCHES-PER-FRAME ordering witness
#     (two bridge calls in one frame; the later wins: changed=4096 + oracle
#     mismatches=0), the PARTIAL-UPDATE CONTAINMENT witness (n=1540 = rows_full
#     6 + rem 4 - the two-box copy path with a pixel-visible remainder:
#     changed=65 / unchanged=4031 + oracle mismatches=0), and the interop
#     invalid-input fail-closed battery;
#   - the run is CAPTURE-DIAGNOSTIC-FREE (zero "nh3d: uncaptured device error"
#     lines - the C-fixed compute creation windows are clean; the gate sanity).
# LEG STATUS (standing gaps, documented honestly): mac (Darwin) + linux are
# the GPU legs; Windows has no offscreen readback path here (the win host is
# windowed-only in this repo's check infrastructure) and wasip1 has no GPU -
# both SKIP with exit 0 like host-depth-check.sh's OS gate. The authoritative
# numeric validation of the whole lane lives in scripts/host-depth-check.sh
# (section W); this script carries the consumer demo.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
REPO=$PWD
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

OS=$(uname -s)
case "$OS" in
  Darwin)
    VENDOR_DIR="packages/niubee.host/vendor"
    LIBENV_VAR="DYLD_LIBRARY_PATH"
    WGPU_LIB="libwgpu_native.dylib"
    ;;
  Linux)
    VENDOR_DIR="packages/niubee.host/vendor-linux"
    LIBENV_VAR="LD_LIBRARY_PATH"
    WGPU_LIB="libwgpu_native.so"
    ;;
  *)
    echo "SKIP: $OS has no native GPU host leg (standing gaps: win-offscreen readback; wasip1 GPU)."
    exit 0
    ;;
esac

if [ ! -f "$VENDOR_DIR/lib/$WGPU_LIB" ]; then
  echo "FAIL: $VENDOR_DIR/lib/$WGPU_LIB missing - run scripts/fetch-wgpu.sh first."
  exit 1
fi

echo "== compute-demo: build =="
blood build compute.demo.main --dev -o "$WORK/compute-demo"

echo "== compute-demo: run 1 (witness contract) =="
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/compute-demo" > "$WORK/run1.log" 2>&1
if ! grep -q "compute-demo: ALL GREEN" "$WORK/run1.log"; then
  echo "FAIL: run 1 did not reach ALL GREEN"
  cat "$WORK/run1.log"
  exit 1
fi
# Every witness line must be present with its exact expected value (the
# element-wise oracles live IN the binary; the script greps their results).
# Dispatch shape: n=200 (not a workgroup multiple) -> ceil(200/64)=4 workgroups.
for w in \
  "compute-demo: n=200 workgroups=4" \
  "compute-demo: oracle mismatches=0" \
  "compute-demo: probe i=0 out=1.0 expect=1.0 ok=true" \
  "compute-demo: probe i=1 out=3.0 expect=3.0 ok=true" \
  "compute-demo: probe i=199 out=399.0 expect=399.0 ok=true" \
  "compute-demo: guard kept=56 sentinel=-999.0" \
  "compute-demo: determinism diff=0" \
  "compute-demo: distinct changed=200" \
  "compute-demo: distinct oracle mismatches=0" \
  "compute-demo: invalid input refused" \
  "compute-demo: interop pre-lane refused" \
  "compute-demo: interop oracle mismatches=0" \
  "compute-demo: interop probe i2-00 got=(0,160,128,255) want=(0,160,128,255) ok=true" \
  "compute-demo: interop probe i2-3232 got=(128,130,130,255) want=(128,130,130,255) ok=true" \
  "compute-demo: interop probe i2-6363 got=(128,254,254,255) want=(128,254,254,255) ok=true" \
  "compute-demo: interop frame non-vacuous" \
  "compute-demo: wrote /tmp/compute-demo-interop.bin" \
  "compute-demo: interop determinism diff=0" \
  "compute-demo: interop distinct changed=4096" \
  "compute-demo: interop distinct oracle mismatches=0" \
  "compute-demo: interop multi-dispatch changed=4096" \
  "compute-demo: interop multi-dispatch oracle mismatches=0" \
  "compute-demo: interop partial changed=65" \
  "compute-demo: interop partial unchanged=4031" \
  "compute-demo: interop partial oracle mismatches=0" \
  "compute-demo: interop invalid input refused" \
  "compute-demo: artifact bytes=1024"; do
  if ! grep -q "$w" "$WORK/run1.log"; then
    echo "FAIL: witness '$w' missing from run 1"
    exit 1
  fi
done
# The count-guard non-vacuity witness must report a NONZERO kept count (the
# tail [200,256) holds the sentinel - a vacuous 0 would mean the guard wrote
# past n OR the sentinel was never set; the exact value 56 is pinned above).
if ! grep -Eq "guard kept=[1-9][0-9]*" "$WORK/run1.log"; then
  echo "FAIL: guard kept/content witness missing or vacuous"
  grep "guard kept" "$WORK/run1.log" || true
  exit 1
fi
# CAPTURE-DIAGNOSTIC-FREE: the C-fixed compute creation windows are clean
# (zero Path-A errors for the whole run - the gate sanity pinned at the
# consumer level).
NCB=$(grep -c "nh3d: uncaptured device error" "$WORK/run1.log" || true)
if [ "$NCB" != "0" ]; then
  echo "FAIL: expected 0 captured diagnostics, got $NCB"
  exit 1
fi
if [ ! -f /tmp/compute-demo-out.bin ]; then
  echo "FAIL: raw artifact missing"
  exit 1
fi
cp /tmp/compute-demo-out.bin "$WORK/demo1.bin"
if [ ! -f /tmp/compute-demo-interop.bin ]; then
  echo "FAIL: interop artifact missing"
  exit 1
fi
# Size pin: the full-coverage frame is 64*64*4 = 16384 BGRA bytes.
if [ "$(wc -c < /tmp/compute-demo-interop.bin | tr -d ' ')" != "16384" ]; then
  echo "FAIL: interop artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-interop.bin "$WORK/interop1.bin"

echo "== compute-demo: run 2 (artifact-level determinism) =="
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/compute-demo" > "$WORK/run2.log" 2>&1
if ! grep -q "compute-demo: ALL GREEN" "$WORK/run2.log"; then
  echo "FAIL: run 2 did not reach ALL GREEN"
  cat "$WORK/run2.log"
  exit 1
fi
cp /tmp/compute-demo-out.bin "$WORK/demo2.bin"
cp /tmp/compute-demo-interop.bin "$WORK/interop2.bin"
if ! cmp -s "$WORK/demo1.bin" "$WORK/demo2.bin"; then
  echo "FAIL: raw artifact differs across runs (non-deterministic output)"
  exit 1
fi
if ! cmp -s "$WORK/interop1.bin" "$WORK/interop2.bin"; then
  echo "FAIL: interop artifact differs across runs (non-deterministic output)"
  exit 1
fi

echo "compute-demo-check: ALL GREEN (native $OS; raw LE-f32 + interop BGRA artifacts byte-identical across runs)"
