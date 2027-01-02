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
#   - R251 user-vertex stage: the scaled-palette probes (displaced centers
#     read the axis colors EXACTLY; the original outer centers read the CLEAR
#     color - the geometry provably moved), the vertex framediff teeth, the
#     vertex determinism identity, the invalid-VERTEX fail-closed contract
#     (register CPU-side / draw fails closed / scene no-mutation / recovery
#     byte-identical), and the FALLBACK NEUTRALITY (re-registering the
#     fragment-only source restores vs_mesh BYTE-IDENTICALLY to the palette
#     frame - framediff=0);
#   - R252 user uniforms (wave 1): the mention-gated group-1 lane - the
#     userv-mentioning source reads time/seed/tint through the DEDICATED
#     uniform bind group; the three per-quad probes discriminate ALL THREE
#     fields (the fixed-step clock 1/64 per draw makes the submesh draws read
#     time 0 / 1/64 / 2/64 -> R = 0 / 4 / 8; seed 0.25 -> G=64; tint.r 0.2 ->
#     B=51 - the BGRA8Unorm target normalizes at store, NO pre-scaling), the
#     uniform framediff teeth, the determinism via the documented re-
#     registration clock reset (framediff=0);
#   - R253 user uniform setters (wave 2): hd_set_user_uniform_seed /
#     hd_set_user_uniform_tint deliver NEW values through the module state the
#     userv lane uploads per draw - seed 0.75 -> G=191 + tint.r 1.0 -> B=255
#     EXACTLY at the three quad probes (the re-registration before the draw
#     witnesses the PERSISTENCE semantic AND resets the clock so R = 0 / 4 / 8
#     again), the setter framediff teeth vs the pinned-default frame, the NaN
#     gate refusals (local finiteness gates refuse BEFORE FFI) with a
#     behavioral no-mutation anchor (framediff=0 redraw), and the DEFAULT-
#     RESTORE neutrality anchor (restoring 0.25 / (0.2,0.4,0.6,1.0) reproduces
#     the R252 uniform frame BYTE-IDENTICALLY - framediff=0);
#   - R254 per-draw material slots (wave 1): hd_set_material_slot /
#     hd_use_material_slot extend the parameterization to PER-DRAW granularity
#     - the SD_SRC_MAT source self-declares the binding-6 MatU uniform (the
#     prelude covers 0..5; the user pipeline's group 0 wraps the shared main
#     layout whose binding 6 IS the per-draw-uploaded matub) and outputs the
#     albedo factors directly: the GLOBAL-MODE control frame reads white
#     (255,255,255 - the selector's -1 default keeps the pre-R254 path),
#     slot0 delivers RED (255,0,0) + slot1 delivers BLUE (0,0,255) at all
#     three quad probes (the framediff=1568 teeth), ONE composed frame carries
#     red quad L AND blue quads M/R from TWO consecutive draw calls (the
#     material-variety proof - the L-first order is required: a same-geometry
#     redraw at equal depth fails the LESS depth test), and clearing the
#     selector reproduces the control frame BYTE-IDENTICALLY (framediff=0 -
#     the slot round-trip left nothing behind);
#   - R259 per-draw material slots (wave 2): hd_set_material_slot_emission /
#     hd_set_material_slot_unlit close the R254 wave-1 scope exclusion (SIBLING
#     ENTRIES - the wave-1 signatures unchanged) - the SD_SRC_EMIS source reads
#     the EMISSION triplet directly (slot2 (1.0,0.75,0.25) -> (255,191,64)
#     EXACTLY at all three quad probes - the BGRA8Unorm store normalizes at
#     write, NO pre-scaling; the global-mode control reads (0,0,0)), the
#     SD_SRC_UNLS source reads the UNLIT flag (OFF black -> ON white; the
#     within-source framediff=2352 is the teeth), and restoring the flag +
#     clearing the selector reproduces the OFF-baseline frame BYTE-IDENTICALLY
#     (framediff=0 - the field round-trip left nothing behind). NOTE: fs_comp
#     forces the composited alpha to 1.0, so the oracles ride RGB only;
#   - R260 per-draw material slots (wave 3): hd_set_material_slot_occ_strength /
#     hd_set_material_slot_nrm_scale close the remaining cleanly-bounded material
#     fields (SIBLING ENTRIES - every existing signature unchanged; BOTH fields
#     ride the MatU SLOT RECORD - occ at s[6], nrm at s[7] = the WGSL pad2 field
#     - delivered by the slot-upload memcpy verbatim). The SD_SRC_OCCS source
#     reads the occ_strength field directly (the global-mode control reads WHITE
#     255 EXACTLY; slot2 occ 0.25 -> (64,64,64) EXACTLY - 0.25 -> 63.75 -> 64
#     round-to-nearest at the BGRA8Unorm store, NO pre-scaling; the within-source
#     framediff=2352 is the teeth), and the SD_SRC_NRMS source reads pad2 (the
#     table-default twin reads 255 EXACTLY; slot2 nrm 0.75 -> (191,191,191)
#     EXACTLY - 0.75 -> 191.25 -> 191; the framediff=2352 is the teeth); restoring
#     both factors + clearing the selector reproduces the control frame
#     BYTE-IDENTICALLY (framediff=0 - the field round-trip left nothing behind).
#     CONSUMPTION NOTE (honest scope): occ_strength is consumed by every lit
#     main-lane stage (the depth-check ST3e pins the PBR-lane consumption
#     end-to-end); nrm_scale's ONLY consumer (fs_mesh_pbr_tbn) runs through the
#     dedicated tan entries whose uploads keep the global state (the R254
#     header's documented wave-1 deferral) - the demo pins DELIVERY of the slot
#     record's fields;
#   - R268 per-draw material slots (wave 5): hd_set_material_slot_alpha closes
#     the LAST missing field of the per-draw glTF material vocabulary - and the
#     R135 TRANSPARENCY capability becomes PER-DRAW (SIBLING ENTRY - every
#     existing signature unchanged; the selection gate reads the EFFECTIVE
#     alpha from the selected slot record's s[3], else the module-global). This
#     section runs on the REAL material lane (the user shader disabled - the
#     USER knob would structurally exclude the transparency selection): the MU
#     canvas frame reads (100,100,100) EXACTLY at all three probes (the global
#     opaque path); the MV SLOT-ALPHA BLEND draws a small fg quad (closer z,
#     clear_first=0) under slot3 (emission (200,50,150)/255 + unlit + alpha
#     0.5) -> the center probe reads the src-over blend (150,75,125) EXACTLY
#     while the L/R probes (outside the fg footprint) stay (100,100,100) - the
#     per-draw granularity made visible (the framediff=192 teeth); the MW
#     OPAQUE CONTRAST (slot3 alpha 1.0) keeps the selection on the OPAQUE
#     pipeline -> the raw overwrite (200,50,150) EXACTLY (the framediff=192
#     teeth vs MV); the MX CROSS-MODE NEUTRALITY (selector cleared + the global
#     fg state matched to slot3's record) reproduces the MW frame BYTE-
#     IDENTICALLY (framediff=0). NOTE: fs_comp forces the composited alpha to
#     1.0, so the oracles ride RGB only (the R259 constraint); the atlas tile
#     at uv (0,0) is tile 0 (alpha 255) so ea = 0.5 x 1.0 exact, NO pre-scaling;
#   - the BMP witnesses (/tmp/shader-demo-normal.bmp + the R251
#     /tmp/shader-demo-vsdisp.bmp + the R252 /tmp/shader-demo-uniform.bmp +
#     the R254 /tmp/shader-demo-matslot.bmp + the R259
#     /tmp/shader-demo-emislot.bmp + the R268 /tmp/shader-demo-slotalpha.bmp)
#     exist and are each BYTE-IDENTICAL across two independent process runs
#     (artifact-level determinism).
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
  "recovery framediff=0" \
  "probe V-L (55,48) rgb=(255,0,0) expect (255,0,0)" \
  "probe V-M (64,48) rgb=(0,255,0) expect (0,255,0)" \
  "probe V-R (72,48) rgb=(0,0,255) expect (0,0,255)" \
  "probe V-oldL (46,48) rgb=(3,3,6) expect (3,3,6)" \
  "probe V-oldR (81,48) rgb=(3,3,6) expect (3,3,6)" \
  "vertex framediff=2016" \
  "vertex determinism framediff=0" \
  "invalid vertex contract held (draw failed closed)" \
  "invalid vertex no-mutation framediff=0" \
  "vertex recovery framediff=0" \
  "probe U-L (46,48) rgb=(0,64,51) expect (0,64,51)" \
  "probe U-M (64,48) rgb=(4,64,51) expect (4,64,51)" \
  "probe U-R (81,48) rgb=(8,64,51) expect (8,64,51)" \
  "uniform framediff=2352" \
  "uniform determinism framediff=0" \
  "probe W2-L (46,48) rgb=(0,191,255) expect (0,191,255)" \
  "probe W2-M (64,48) rgb=(4,191,255) expect (4,191,255)" \
  "probe W2-R (81,48) rgb=(8,191,255) expect (8,191,255)" \
  "uniform setter framediff=1568" \
  "uniform setter no-mutation framediff=0" \
  "uniform setter restore framediff=0" \
  "probe MA-L (46,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MA-M (64,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MA-R (81,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MB-L (46,48) rgb=(255,0,0) expect (255,0,0)" \
  "probe MB-M (64,48) rgb=(255,0,0) expect (255,0,0)" \
  "probe MB-R (81,48) rgb=(255,0,0) expect (255,0,0)" \
  "probe MC-L (46,48) rgb=(0,0,255) expect (0,0,255)" \
  "probe MC-M (64,48) rgb=(0,0,255) expect (0,0,255)" \
  "probe MC-R (81,48) rgb=(0,0,255) expect (0,0,255)" \
  "material slot framediff=1568" \
  "probe MD-L (46,48) rgb=(255,0,0) expect (255,0,0)" \
  "probe MD-M (64,48) rgb=(0,0,255) expect (0,0,255)" \
  "probe MD-R (81,48) rgb=(0,0,255) expect (0,0,255)" \
  "material neutrality framediff=0" \
  "probe MF-L (46,48) rgb=(0,0,0) expect (0,0,0)" \
  "probe MF-M (64,48) rgb=(0,0,0) expect (0,0,0)" \
  "probe MF-R (81,48) rgb=(0,0,0) expect (0,0,0)" \
  "probe MG-L (46,48) rgb=(255,191,64) expect (255,191,64)" \
  "probe MG-M (64,48) rgb=(255,191,64) expect (255,191,64)" \
  "probe MG-R (81,48) rgb=(255,191,64) expect (255,191,64)" \
  "probe MN-L (46,48) rgb=(0,0,0) expect (0,0,0)" \
  "probe MN-M (64,48) rgb=(0,0,0) expect (0,0,0)" \
  "probe MN-R (81,48) rgb=(0,0,0) expect (0,0,0)" \
  "probe MO-L (46,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MO-M (64,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MO-R (81,48) rgb=(255,255,255) expect (255,255,255)" \
  "emission unlit framediff=2352" \
  "emission field neutrality framediff=0" \
  "probe MP-L (46,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MP-M (64,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MP-R (81,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MQ-L (46,48) rgb=(64,64,64) expect (64,64,64)" \
  "probe MQ-M (64,48) rgb=(64,64,64) expect (64,64,64)" \
  "probe MQ-R (81,48) rgb=(64,64,64) expect (64,64,64)" \
  "occ framediff=2352" \
  "probe MR-L (46,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MR-M (64,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MR-R (81,48) rgb=(255,255,255) expect (255,255,255)" \
  "probe MS-L (46,48) rgb=(191,191,191) expect (191,191,191)" \
  "probe MS-M (64,48) rgb=(191,191,191) expect (191,191,191)" \
  "probe MS-R (81,48) rgb=(191,191,191) expect (191,191,191)" \
  "nrm framediff=2352" \
  "occ nrm field neutrality framediff=0" \
  "probe MU-L (46,48) rgb=(100,100,100) expect (100,100,100)" \
  "probe MU-M (64,48) rgb=(100,100,100) expect (100,100,100)" \
  "probe MU-R (81,48) rgb=(100,100,100) expect (100,100,100)" \
  "probe MV-L (46,48) rgb=(100,100,100) expect (100,100,100)" \
  "probe MV-M (64,48) rgb=(150,75,125) expect (150,75,125)" \
  "probe MV-R (81,48) rgb=(100,100,100) expect (100,100,100)" \
  "slot-alpha blend framediff=192" \
  "probe MW-L (46,48) rgb=(100,100,100) expect (100,100,100)" \
  "probe MW-M (64,48) rgb=(200,50,150) expect (200,50,150)" \
  "probe MW-R (81,48) rgb=(100,100,100) expect (100,100,100)" \
  "slot-alpha opaque framediff=192" \
  "slot-alpha neutrality framediff=0" \
  "fallback framediff=0"; do
  if ! grep -q "$w" "$WORK/run1.log"; then
    echo "FAIL: witness '$w' missing from run 1"
    exit 1
  fi
done
# The captured-diagnostic path fired exactly TWICE (one per bad registration -
# the invalid FRAGMENT source + the R251 invalid VERTEX source; the Phase-0
# contract's logging half; flood-bounding keeps it at ONE line per bad
# registration for the whole run - the latch prevents retry churn).
NCB=$(grep -c "nh3d: uncaptured device error" "$WORK/run1.log" || true)
if [ "$NCB" != "2" ]; then
  echo "FAIL: expected exactly 2 captured diagnostics, got $NCB"
  exit 1
fi
if [ ! -f /tmp/shader-demo-normal.bmp ]; then
  echo "FAIL: BMP witness missing"
  exit 1
fi
if [ ! -f /tmp/shader-demo-vsdisp.bmp ]; then
  echo "FAIL: R251 vertex BMP witness missing"
  exit 1
fi
cp /tmp/shader-demo-normal.bmp "$WORK/demo1.bmp"
cp /tmp/shader-demo-vsdisp.bmp "$WORK/vsdisp1.bmp"
if [ ! -f /tmp/shader-demo-uniform.bmp ]; then
  echo "FAIL: R252 uniform BMP witness missing"
  exit 1
fi
cp /tmp/shader-demo-uniform.bmp "$WORK/uniform1.bmp"
if [ ! -f /tmp/shader-demo-matslot.bmp ]; then
  echo "FAIL: R254 material-slot BMP witness missing"
  exit 1
fi
cp /tmp/shader-demo-matslot.bmp "$WORK/matslot1.bmp"
if [ ! -f /tmp/shader-demo-emislot.bmp ]; then
  echo "FAIL: R259 emission/unlit-slot BMP witness missing"
  exit 1
fi
cp /tmp/shader-demo-emislot.bmp "$WORK/emislot1.bmp"
if [ ! -f /tmp/shader-demo-occnrm.bmp ]; then
  echo "FAIL: R260 occ/nrm-slot BMP witness missing"
  exit 1
fi
cp /tmp/shader-demo-occnrm.bmp "$WORK/occnrm1.bmp"
if [ ! -f /tmp/shader-demo-slotalpha.bmp ]; then
  echo "FAIL: R268 slot-alpha BMP witness missing"
  exit 1
fi
cp /tmp/shader-demo-slotalpha.bmp "$WORK/slotalpha1.bmp"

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
cp /tmp/shader-demo-vsdisp.bmp "$WORK/vsdisp2.bmp"
if ! cmp -s "$WORK/vsdisp1.bmp" "$WORK/vsdisp2.bmp"; then
  echo "FAIL: R251 vertex BMP differs across runs (non-deterministic artifact)"
  exit 1
fi
cp /tmp/shader-demo-uniform.bmp "$WORK/uniform2.bmp"
if ! cmp -s "$WORK/uniform1.bmp" "$WORK/uniform2.bmp"; then
  echo "FAIL: R252 uniform BMP differs across runs (non-deterministic artifact)"
  exit 1
fi
cp /tmp/shader-demo-matslot.bmp "$WORK/matslot2.bmp"
if ! cmp -s "$WORK/matslot1.bmp" "$WORK/matslot2.bmp"; then
  echo "FAIL: R254 material-slot BMP differs across runs (non-deterministic artifact)"
  exit 1
fi
cp /tmp/shader-demo-emislot.bmp "$WORK/emislot2.bmp"
if ! cmp -s "$WORK/emislot1.bmp" "$WORK/emislot2.bmp"; then
  echo "FAIL: R259 emission/unlit-slot BMP differs across runs (non-deterministic artifact)"
  exit 1
fi
cp /tmp/shader-demo-occnrm.bmp "$WORK/occnrm2.bmp"
if ! cmp -s "$WORK/occnrm1.bmp" "$WORK/occnrm2.bmp"; then
  echo "FAIL: R260 occ/nrm-slot BMP differs across runs (non-deterministic artifact)"
  exit 1
fi
cp /tmp/shader-demo-slotalpha.bmp "$WORK/slotalpha2.bmp"
if ! cmp -s "$WORK/slotalpha1.bmp" "$WORK/slotalpha2.bmp"; then
  echo "FAIL: R268 slot-alpha BMP differs across runs (non-deterministic artifact)"
  exit 1
fi

echo "shader-demo-check: ALL GREEN (native $OS; BMPs byte-identical across runs)"
