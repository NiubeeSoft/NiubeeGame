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
#   - the PARTICLE section (Arc C deepening part 3 - the stateful integrator +
#     the particle-view consumer) holds: the pre-lane refusals (step before
#     seed / view before bridge - U2 forms), the frame-0 BOX-TEST exact pixel
#     oracle (lit iff |(bx+0.5)/64-x|<0.02 && |(by+0.5)/64-y|<0.02 for some
#     particle - the abs+compare test has no sqrt/FMA exposure, so NO tolerance)
#     + the greppable dot probes, the STATEFUL multi-frame advance (the CPU
#     closed-form mirror matches EXACTLY at every frame: oracle mismatches=0;
#     the y positions AND vy velocities differ from frame-0: motion=48), the
#     PIXEL-MOTION witness (the dots moved: changed=432 bytes = 144 pixels x 3
#     RGB bytes - disjoint 3x3 blocks between frames 0 and 3) + the frame-3
#     oracle, the CONTAINMENT-through-the-bounce witness (violations=0 + the
#     bounce branch mirrored exactly + non-vacuous final y=0.125), the
#     determinism diff=0 + BOTH particle artifacts (/tmp/compute-demo-particles.
#     bin 128 bytes LE f32; /tmp/compute-demo-pview.bin 16384 bytes BGRA) BYTE-
#     IDENTICAL across runs, and the particle invalid-input fail-closed battery;
#   - the TIGHT-LOOP cross-call persistence witness (the part-6 round's
#     investigation pin): 16 CONSECUTIVE step calls = 16 back-to-back UNFENCED
#     submits with NO intervening observation, from a fresh seed - the readback
#     must match the CPU mirror (16 frames integrated op-for-op WITHOUT any
#     intermediate readback) EXACTLY element-wise (mismatches=0), the state must
#     have moved (motion=16 = 2 samples x 8 particles; the bounce branch fires
#     at frame 4 - non-vacuous guard), and a second identical 16-step sequence
#     must be BYTE-IDENTICAL (determinism diff=0). This pins the R128 lane's
#     cross-call persistence as STRUCTURALLY safe under the engine's call
#     patterns (queue ordering + Metal hazard tracking; the full barrier-
#     semantics verdict lives in render3d_common.h's part-6 section) - not
#     luck, not scheduling;
#   - the SKINNING section (Arc C deepening part 5 - the GPU-skinning consumer:
#     compute-written bone palette + skinned vertices consumed through the
#     mesh lane's stride-32 vertex layout via a Storage|VERTEX buffer) holds:
#     the pre-lane refusals (render/pose/readback before setup - U2 forms), the
#     invalid-input battery (empty/odd streams, OOB index, bad vp length), the
#     frame-0/1/2 EXACT readback oracles on the dyadic-exact schedule (identity
#     / T(0.5,0.25,0) / Ry(90-deg) poses - BIT-EXACT vs the CPU mirror, zero
#     FMA exposure; frame 2 is the matrix-multiply witness), the frame-0 pixel
#     census pin (lit=338 - the rasterization census of the compute-written
#     vertex stream) + non-vacuity, the PIXEL MOTION witness (the T-pose frame
#     differs: changed=417 bytes - the first measurement of 723 was caught by
#     this pin against an attr-slot construction bug; 417 is the corrected
#     value both suites pin), the determinism diff=0 (re-setup + re-pose),
#     and BOTH skinning artifacts (/tmp/compute-demo-skin.bin 320 bytes LE f32
#     [palette | skinned verts]; /tmp/compute-demo-skinview.bin 16384 bytes
#     BGRA) BYTE-IDENTICAL across runs;
#   - the SHADED-SKINNING section (Arc C deepening part 7 - the skinning
#     shading + depth integration: fs_skin applies the mesh lane's Lambert
#     composition over the compute-sketched normal + the standing depth-stencil
#     attachment) holds: the two-quad F0 shading oracle EXACT (LEFT normal
#     (0,0,1) LIT (255,153,51) + RIGHT normal (1,0,0) UNLIT (64,38,13) in ONE
#     frame - the lighting response differs across normals; both normals unit +
#     axis-aligned so every dot against light (0,0,1) is EXACTLY {-1,0,1} and
#     normalize is exact under ANY lowering - the P0 probe record: WGSL
#     normalize == the CPU mirror on 12/16 probes, worst case ONE ulp; UNORM
#     round-to-nearest confirmed 63.75 -> 64), the F1 pose-response oracle
#     EXACT (bone0 Rx(45-deg): the left normal (0,-0.70710677,0.70710677) has
#     an EXACTLY 1.0 f32 self-dot -> lam exact -> (199,119,40), robust to +-2
#     ulp; the right quad unchanged; pose-diff changed=510 non-vacuous), the
#     twin-render determinism diff=0, the DEPTH WITNESS (re-fill z=0.5 dyadic +
#     static mesh-lane quad z=0.25: static FIRST (clear), strip SECOND (load)
#     -> overlap-kept=true (the strip fails Less against 0.25 - THE TEETH: drop
#     the depth attachment and the strip overwrites) + the depth readback pins
#     overlap=0.25 / strip=0.5 / bg=1.0 EXACTLY (the probe-measured convention:
#     depth = clip_z/w DIRECTLY, visible range [0,1])), the invalid-input
#     battery (bad light length / clear_first=2 refuse at the local gates), and
#     the skinshade view artifact (/tmp/compute-demo-skinshade.bin 16384 bytes
#     BGRA - the F0 lit/unlit frame) BYTE-IDENTICAL across runs;
#   - the SKINNING-SHADOW-SLOT section (Arc C deepening part 8 - the skinning
#     shadow-slot variant: hd_compute_skin_render now samples the engine's
#     SHARED slot-0 shadow map - the fs_mesh composition verbatim - with the
#     light-space position riding the uniform's lvp field and the comparison
#     bias riding the SHARED BiasU uploaded per draw from the standing slot-0
#     knob; ALWAYS-ON, no knob) holds: the ALL-LIT DEGENERATION witness (the
#     receiver renders under an all-lit map -> the shadow-region probe reads
#     FULL LIT (255,153,51,255) - factor 1.0 -> c * 1.0 = c BYTE-EXACT, the
#     neutrality mechanism), the SHADOW WITNESS on the dyadic-exact design
#     (axis-aligned shadow light L=(0,0,1); caster quad z=2.5 over skinned
#     receiver z=0.5 -> the shadow's light-space footprint EQUALS the caster's
#     world xy EXACTLY): shadowed probe (0,0,0,255) + lit probes (255,153,51,
#     255) EXACT + changed=507 non-vacuous + boundary containment, the twin-
#     render determinism diff=0, and the skinshadow view artifact
#     (/tmp/compute-demo-skinshadow.bin 16384 bytes BGRA - the shadowed frame)
#     BYTE-IDENTICAL across runs;
#   - the PART-4 section (Arc C deepening part 4 - the TILED COVERAGE pass +
#     the indirect dispatch) holds: the cover-view-before-cover refusal (U2
#     form; the pre-seed forms are pinned host-side by the zpre run), the
#     frame-0 EXACT coverage oracle (the nearest-sampling texel mapping tx =
#     floor((bx+0.5)*256/64) - probe-proven against the GPU's nearest sampling)
#     + the lit census 393 (= the Y6 box-test census EXACTLY - the two sampling
#     resolutions agree on the dyadic schedule) + the greppable probes, the
#     INDIRECT EQUIVALENCE (4 step_indirect frames vs the CPU mirror EXACT +
#     a regular-step TWIN byte-identical, diff=0), the PIXEL MOTION through the
#     coverage path (frame differs: changed=2340 bytes = 780 pixels x 3 RGB
#     bytes + the frame-3 oracle EXACT), the PRODUCTION-SCALE witness (1024
#     particles, 32x32 grid: oracle EXACT + the saturated census 4096), the
#     determinism diff=0 + BOTH part-4 artifacts (/tmp/compute-demo-indirect.
#     bin 2080 bytes LE f32; /tmp/compute-demo-coview.bin 16384 bytes BGRA)
#     BYTE-IDENTICAL across runs;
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
  "compute-demo: artifact bytes=1024" \
  "compute-demo: particles pre-lane refused" \
  "compute-demo: particles seeded n=8" \
  "compute-demo: particles frame0 oracle mismatches=0" \
  "compute-demo: particles probe cp-3-8 got_lit=true want_lit=true alpha=255 ok=true" \
  "compute-demo: particles probe cp-3-20 got_lit=false want_lit=false alpha=255 ok=true" \
  "compute-demo: particles frame0 non-vacuous" \
  "compute-demo: wrote /tmp/compute-demo-pview.bin" \
  "compute-demo: particles multi-frame oracle mismatches=0" \
  "compute-demo: particles multi-frame motion=48" \
  "compute-demo: particles pixel motion changed=432" \
  "compute-demo: particles frame3 oracle mismatches=0" \
  "compute-demo: particles containment violations=0 bounce-mirror mismatches=0" \
  "compute-demo: particles bounce witnessed (final y=0.125)" \
  "compute-demo: particles determinism diff=0" \
  "compute-demo: wrote /tmp/compute-demo-particles.bin" \
  "compute-demo: particles invalid input refused" \
  "compute-demo: particles tight-loop oracle mismatches=0" \
  "compute-demo: particles tight-loop motion=16" \
  "compute-demo: particles tight-loop determinism diff=0" \
  "compute-demo: cover pre-lane refused" \
  "compute-demo: cover frame0 oracle mismatches=0" \
  "compute-demo: cover frame0 lit=393" \
  "compute-demo: particles probe cv-3-8 got_lit=true want_lit=true alpha=255 ok=true" \
  "compute-demo: particles probe cv-3-20 got_lit=false want_lit=false alpha=255 ok=true" \
  "compute-demo: cover frame0 non-vacuous" \
  "compute-demo: wrote /tmp/compute-demo-coview.bin" \
  "compute-demo: cover indirect oracle mismatches=0" \
  "compute-demo: cover indirect twin diff=0" \
  "compute-demo: cover frame3 oracle mismatches=0" \
  "compute-demo: cover pixel motion changed=2340" \
  "compute-demo: cover scale oracle mismatches=0" \
  "compute-demo: cover scale lit=4096" \
  "compute-demo: cover scale n=1024 production-scale witness" \
  "compute-demo: cover determinism diff=0" \
  "compute-demo: wrote /tmp/compute-demo-indirect.bin" \
  "compute-demo: skin pre-lane refused" \
  "compute-demo: skin invalid input refused" \
  "compute-demo: skin frame0 oracle mismatches=0" \
  "compute-demo: probe skin-pal0-0 out=1.0 expect=1.0 ok=true" \
  "compute-demo: probe skin-pal0-12 out=0.0 expect=0.0 ok=true" \
  "compute-demo: probe skin-vert0-x out=-1.0 expect=-1.0 ok=true" \
  "compute-demo: probe skin-vert0-y out=0.0 expect=0.0 ok=true" \
  "compute-demo: skin frame0 lit=338" \
  "compute-demo: skin frame0 non-vacuous" \
  "compute-demo: wrote /tmp/compute-demo-skinview.bin" \
  "compute-demo: skin frame1 oracle mismatches=0" \
  "compute-demo: skin pixel motion changed=417" \
  "compute-demo: skin frame2 oracle mismatches=0" \
  "compute-demo: skin determinism diff=0" \
  "compute-demo: wrote /tmp/compute-demo-skin.bin" \
  "compute-demo: skinshade F0 left=(255,153,51,255) right=(64,38,13,255)" \
  "compute-demo: skinshade F0 oracle exact (lit+unlit in one frame)" \
  "compute-demo: skinshade F1 left=(199,119,40,255) right=(64,38,13,255)" \
  "compute-demo: skinshade pose-diff changed=510" \
  "compute-demo: skinshade determinism diff=0" \
  "compute-demo: wrote /tmp/compute-demo-skinshade.bin" \
  "compute-demo: skinshade overlap-kept=true" \
  "compute-demo: skinshade depth-readback count=4096" \
  "compute-demo: skinshade depth overlap=0.25 strip=0.5 bg=1.0" \
  "compute-demo: skinshade invalid input refused" \
  "compute-demo: skinshadow all-lit shadowpos=(255,153,51,255)" \
  "compute-demo: skinshadow all-lit degeneration exact (factor 1.0 -> full LIT)" \
  "compute-demo: skinshadow shadowed shadowpos=(0,0,0,255) litpos=(255,153,51,255)" \
  "compute-demo: skinshadow changed=507" \
  "compute-demo: skinshadow shadow oracle exact (shadowed BLACK + lit LIT)" \
  "compute-demo: skinshadow determinism diff=0" \
  "compute-demo: wrote /tmp/compute-demo-skinshadow.bin"; do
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
# Particle-section artifacts: the final-state readback (32 f32 = 128 bytes LE)
# and the frame-0 particle view (64*64*4 = 16384 BGRA bytes).
if [ ! -f /tmp/compute-demo-particles.bin ]; then
  echo "FAIL: particle state artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-particles.bin | tr -d ' ')" != "128" ]; then
  echo "FAIL: particle state artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-particles.bin "$WORK/particles1.bin"
if [ ! -f /tmp/compute-demo-pview.bin ]; then
  echo "FAIL: particle view artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-pview.bin | tr -d ' ')" != "16384" ]; then
  echo "FAIL: particle view artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-pview.bin "$WORK/pview1.bin"
# Part-4 artifacts: the indirect-final state readback (520 f32 = 2080 bytes LE)
# and the frame-0 coverage view (64*64*4 = 16384 BGRA bytes).
if [ ! -f /tmp/compute-demo-indirect.bin ]; then
  echo "FAIL: indirect state artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-indirect.bin | tr -d ' ')" != "2080" ]; then
  echo "FAIL: indirect state artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-indirect.bin "$WORK/indirect1.bin"
if [ ! -f /tmp/compute-demo-coview.bin ]; then
  echo "FAIL: coverage view artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-coview.bin | tr -d ' ')" != "16384" ]; then
  echo "FAIL: coverage view artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-coview.bin "$WORK/coview1.bin"
# Skinning-section artifacts: the final-frame state readback ([palette |
# skinned verts] = 80 f32 = 320 bytes LE) and the frame-0 skinning view
# (64*64*4 = 16384 BGRA bytes).
if [ ! -f /tmp/compute-demo-skin.bin ]; then
  echo "FAIL: skin state artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-skin.bin | tr -d ' ')" != "320" ]; then
  echo "FAIL: skin state artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-skin.bin "$WORK/skin1.bin"
if [ ! -f /tmp/compute-demo-skinview.bin ]; then
  echo "FAIL: skin view artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-skinview.bin | tr -d ' ')" != "16384" ]; then
  echo "FAIL: skin view artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-skinview.bin "$WORK/skinview1.bin"
# Part-7 artifacts: the shaded-skinning F0 view (the lit/unlit two-quad frame;
# 64*64*4 = 16384 BGRA bytes; cross-run byte-identity below).
if [ ! -f /tmp/compute-demo-skinshade.bin ]; then
  echo "FAIL: skinshade view artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-skinshade.bin | tr -d ' ')" != "16384" ]; then
  echo "FAIL: skinshade view artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-skinshade.bin "$WORK/skinshade1.bin"
# Part-8 artifacts: skinning shadow-slot SHADOWED view (caster-over-receiver
# frame with dyadic-exact shadow boundary; 64*64*4 = 16384 BGRA bytes;
# cross-run byte-identity below).
if [ ! -f /tmp/compute-demo-skinshadow.bin ]; then
  echo "FAIL: skinshadow view artifact missing"
  exit 1
fi
if [ "$(wc -c < /tmp/compute-demo-skinshadow.bin | tr -d ' ')" != "16384" ]; then
  echo "FAIL: skinshadow view artifact wrong size"
  exit 1
fi
cp /tmp/compute-demo-skinshadow.bin "$WORK/skinshadow1.bin"

echo "== compute-demo: run 2 (artifact-level determinism) =="
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/compute-demo" > "$WORK/run2.log" 2>&1
if ! grep -q "compute-demo: ALL GREEN" "$WORK/run2.log"; then
  echo "FAIL: run 2 did not reach ALL GREEN"
  cat "$WORK/run2.log"
  exit 1
fi
cp /tmp/compute-demo-out.bin "$WORK/demo2.bin"
cp /tmp/compute-demo-interop.bin "$WORK/interop2.bin"
cp /tmp/compute-demo-particles.bin "$WORK/particles2.bin"
cp /tmp/compute-demo-pview.bin "$WORK/pview2.bin"
cp /tmp/compute-demo-indirect.bin "$WORK/indirect2.bin"
cp /tmp/compute-demo-coview.bin "$WORK/coview2.bin"
cp /tmp/compute-demo-skin.bin "$WORK/skin2.bin"
cp /tmp/compute-demo-skinview.bin "$WORK/skinview2.bin"
cp /tmp/compute-demo-skinshade.bin "$WORK/skinshade2.bin"
cp /tmp/compute-demo-skinshadow.bin "$WORK/skinshadow2.bin"
if ! cmp -s "$WORK/demo1.bin" "$WORK/demo2.bin"; then
  echo "FAIL: raw artifact differs across runs (non-deterministic output)"
  exit 1
fi
if ! cmp -s "$WORK/interop1.bin" "$WORK/interop2.bin"; then
  echo "FAIL: interop artifact differs across runs (non-deterministic output)"
  exit 1
fi
if ! cmp -s "$WORK/particles1.bin" "$WORK/particles2.bin"; then
  echo "FAIL: particle state artifact differs across runs (non-deterministic integrator)"
  exit 1
fi
if ! cmp -s "$WORK/pview1.bin" "$WORK/pview2.bin"; then
  echo "FAIL: particle view artifact differs across runs (non-deterministic render)"
  exit 1
fi
if ! cmp -s "$WORK/indirect1.bin" "$WORK/indirect2.bin"; then
  echo "FAIL: indirect state artifact differs across runs (non-deterministic indirect dispatch)"
  exit 1
fi
if ! cmp -s "$WORK/coview1.bin" "$WORK/coview2.bin"; then
  echo "FAIL: coverage view artifact differs across runs (non-deterministic coverage render)"
  exit 1
fi
if ! cmp -s "$WORK/skin1.bin" "$WORK/skin2.bin"; then
  echo "FAIL: skin state artifact differs across runs (non-deterministic skinning)"
  exit 1
fi
if ! cmp -s "$WORK/skinview1.bin" "$WORK/skinview2.bin"; then
  echo "FAIL: skin view artifact differs across runs (non-deterministic skinning render)"
  exit 1
fi
if ! cmp -s "$WORK/skinshade1.bin" "$WORK/skinshade2.bin"; then
  echo "FAIL: skinshade view artifact differs across runs (non-deterministic shaded skinning render)"
  exit 1
fi
if ! cmp -s "$WORK/skinshadow1.bin" "$WORK/skinshadow2.bin"; then
  echo "FAIL: skinshadow view artifact differs across runs (non-deterministic shadow-slot render)"
  exit 1
fi

echo "compute-demo-check: ALL GREEN (native $OS; raw LE-f32 + interop BGRA + particle state/view + indirect state/coverage view + skin state/view + skinshade view + skinshadow view artifacts byte-identical across runs)"
