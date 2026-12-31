#!/bin/sh
# Arc C shader-demo check: builds + runs experiments/shader-demo (the
# user-editable-shader consumer demo) on the native GPU hosts and verifies the
# witness contract:
#   - the normal-debug palette renders with EXACT per-quad byte oracles
#     (the binary prints greppable "shader-demo:" probe lines);
#   - the determinism double-run identity holds (framediff=0);
#   - the Phase-0 invalid-shader contract holds at the consumer level
#     (invalid source registers CPU-side, the enabled draw FAILS CLOSED, and
#     re-registering a valid source resets the compile latch - recovery
#     framediff=0);
#   - the BMP witness (/tmp/shader-demo-normal.bmp) exists and is
#     BYTE-IDENTICAL across two independent process runs (artifact-level
#     determinism).
# LEG STATUS (standing gaps, documented honestly): mac (Darwin) + linux are
# the GPU legs; Windows has no offscreen readback path here (the win host is
# windowed-only in this repo's check infrastructure) and wasip1 has no GPU -
# both SKIP with exit 0 like host-depth-check.sh's OS gate. The authoritative
# numeric validation of the whole lane lives in scripts/host-depth-check.sh
# (section U + the leg-4 arcC block); this script carries the consumer demo.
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

echo "== shader-demo: build =="
blood build shader.demo.main --dev -o "$WORK/shader-demo"

echo "== shader-demo: run 1 (witness contract) =="
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/shader-demo" > "$WORK/run1.log" 2>&1
if ! grep -q "shader-demo: ALL GREEN" "$WORK/run1.log"; then
  echo "FAIL: run 1 did not reach ALL GREEN"
  cat "$WORK/run1.log"
  exit 1
fi
# Every witness line must be present with its exact expected value (the
# element-wise oracles live IN the binary; the script greps their results).
for w in \
  "probe L (46,48) rgb=(255,0,0) expect (255,0,0)" \
  "probe M (64,48) rgb=(0,255,0) expect (0,255,0)" \
  "probe R (81,48) rgb=(0,0,255) expect (0,0,255)" \
  "determinism framediff=0" \
  "invalid contract held (draw failed closed)" \
  "recovery framediff=0"; do
  if ! grep -q "$w" "$WORK/run1.log"; then
    echo "FAIL: witness '$w' missing from run 1"
    exit 1
  fi
done
# The captured-diagnostic path fired exactly once (the invalid registration's
# gated compile - the Phase-0 contract's logging half; flood-bounding keeps it
# at one line for the whole run).
NCB=$(grep -c "nh3d: uncaptured device error" "$WORK/run1.log" || true)
if [ "$NCB" != "1" ]; then
  echo "FAIL: expected exactly 1 captured diagnostic, got $NCB"
  exit 1
fi
if [ ! -f /tmp/shader-demo-normal.bmp ]; then
  echo "FAIL: BMP witness missing"
  exit 1
fi
cp /tmp/shader-demo-normal.bmp "$WORK/demo1.bmp"

echo "== shader-demo: run 2 (artifact-level determinism) =="
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/shader-demo" > "$WORK/run2.log" 2>&1
if ! grep -q "shader-demo: ALL GREEN" "$WORK/run2.log"; then
  echo "FAIL: run 2 did not reach ALL GREEN"
  cat "$WORK/run2.log"
  exit 1
fi
cp /tmp/shader-demo-normal.bmp "$WORK/demo2.bmp"
if ! cmp -s "$WORK/demo1.bmp" "$WORK/demo2.bmp"; then
  echo "FAIL: BMP witness differs across runs (non-deterministic artifact)"
  exit 1
fi

echo "shader-demo-check: ALL GREEN (native $OS; BMP byte-identical across runs)"