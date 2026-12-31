#!/bin/sh
# Arc C MRT deepening demo check: builds + runs experiments/mrt-demo (the
# multiple-render-targets consumer demo) on the native GPU hosts and verifies
# the witness contract:
#   - the normal-debug palette renders into the AUXILIARY target (target 1)
#     with EXACT per-quad byte oracles (the binary prints greppable
#     "mrt-demo:" probe lines);
#   - neutrality-within-MRT holds: the MRT frame's scene channel (target 0,
#     via composite) is BYTE-IDENTICAL to the binary baseline frame
#     (framediff=0 element-wise - the fs_mesh computation replicated verbatim);
#   - the documented precedence holds at the consumer level (with the USER knob
#     also ON the MRT variant still wins: framediff=0 vs the binary baseline);
#   - determinism double-run identity holds on BOTH targets (framediff=0);
#   - the invalid-knob contract holds (enabled outside {0,1} refuses closed);
#   - the run is CAPTURE-DIAGNOSTIC-FREE (zero "nh3d: uncaptured device error"
#     lines - the C-fixed MRT creation windows are clean; the gate sanity);
#   - the BMP witness (/tmp/mrt-demo-aux.bmp) exists and is BYTE-IDENTICAL
#     across two independent process runs (artifact-level determinism).
# LEG STATUS (standing gaps, documented honestly): mac (Darwin) + linux are
# the GPU legs; Windows has no offscreen readback path here (the win host is
# windowed-only in this repo's check infrastructure) and wasip1 has no GPU -
# both SKIP with exit 0 like host-depth-check.sh's OS gate. The authoritative
# numeric validation of the whole lane lives in scripts/host-depth-check.sh
# (section V); this script carries the consumer demo.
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

echo "== mrt-demo: build =="
blood build mrt.demo.main --dev -o "$WORK/mrt-demo"

echo "== mrt-demo: run 1 (witness contract) =="
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/mrt-demo" > "$WORK/run1.log" 2>&1
if ! grep -q "mrt-demo: ALL GREEN" "$WORK/run1.log"; then
  echo "FAIL: run 1 did not reach ALL GREEN"
  cat "$WORK/run1.log"
  exit 1
fi
# Every witness line must be present with its exact expected value (the
# element-wise oracles live IN the binary; the script greps their results).
# Probe pixels: the engine's OWN ndc transform of each quad center (the
# on-axis camera makes the mapping closed-form exact; 128x96, fov 60deg,
# eye z=7 -> L (46,48) / M (64,48) / R (81,48), the shader-demo palette).
for w in \
  "neutrality framediff=0" \
  "probe L (46,48) rgb=(255,0,0) expect (255,0,0)" \
  "probe M (64,48) rgb=(0,255,0) expect (0,255,0)" \
  "probe R (81,48) rgb=(0,0,255) expect (0,0,255)" \
  "precedence framediff=0" \
  "determinism scene framediff=0" \
  "determinism aux framediff=0" \
  "invalid knob refused"; do
  if ! grep -q "$w" "$WORK/run1.log"; then
    echo "FAIL: witness '$w' missing from run 1"
    exit 1
  fi
done
# The aux cleared/content non-vacuity witness must report BOTH counts nonzero.
if ! grep -Eq "aux cleared=[1-9][0-9]* content=[1-9][0-9]*" "$WORK/run1.log"; then
  echo "FAIL: aux cleared/content witness missing or vacuous"
  grep "aux cleared" "$WORK/run1.log" || true
  exit 1
fi
# CAPTURE-DIAGNOSTIC-FREE: the C-fixed MRT creation windows are clean (zero
# Path-A errors for the whole run - the gate sanity pinned at the consumer
# level; the invalid-shader diagnostic class belongs to the user lane, which
# this demo never compiles).
NCB=$(grep -c "nh3d: uncaptured device error" "$WORK/run1.log" || true)
if [ "$NCB" != "0" ]; then
  echo "FAIL: expected 0 captured diagnostics, got $NCB"
  exit 1
fi
if [ ! -f /tmp/mrt-demo-aux.bmp ]; then
  echo "FAIL: BMP witness missing"
  exit 1
fi
cp /tmp/mrt-demo-aux.bmp "$WORK/demo1.bmp"

echo "== mrt-demo: run 2 (artifact-level determinism) =="
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/mrt-demo" > "$WORK/run2.log" 2>&1
if ! grep -q "mrt-demo: ALL GREEN" "$WORK/run2.log"; then
  echo "FAIL: run 2 did not reach ALL GREEN"
  cat "$WORK/run2.log"
  exit 1
fi
cp /tmp/mrt-demo-aux.bmp "$WORK/demo2.bmp"
if ! cmp -s "$WORK/demo1.bmp" "$WORK/demo2.bmp"; then
  echo "FAIL: BMP witness differs across runs (non-deterministic artifact)"
  exit 1
fi

echo "mrt-demo-check: ALL GREEN (native $OS; BMP byte-identical across runs)"