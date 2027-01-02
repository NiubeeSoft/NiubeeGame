#!/bin/sh
# Headless contract check for the trimesh-demo showcase (mesh-collision arc
# W4, R240 - the IMPORTER AUTO-WIRING proof): builds twice (native + wasip1
# dual, the hull-demo precedent) and requires the in-binary witness contract -
#   import shape (1 node / 2 mesh records / 44+4 verts / 66+6 indices from the
#     embedded two-primitive GLB),
#   SEVEN oracle vertices found element-wise exact in the imported world
#     meshes (strict f32 - the gen-test-glb.py discipline: expectations are
#     never output of the Blood importer),
#   winding contract re-proved on the imported side (floor triangle ny=1000
#     milli - CCW-from-the-playable-region survived the import),
#   trimesh build (both records: counts exact, vertex positions element-wise
#     identical to the imported meshes - seam fidelity, cached AABB exact),
#   kind 19 sphere floor rest (rest_y=489, asleep),
#   kind 20 valley CONTAINMENT (rest (0, 290), |x| never reaches the walls
#     max_ax=0, never tunnels min_y=289, asleep),
#   kind 21 ridge slide (milestone x_ms=951 past the slope base onto the
#     floor; BLOCKED by the staircase barrier xend=4211 - the fixture's
#     staircase seals the ridge's only z-corridor, a measured W4 finding;
#     never tunnels past the steps, never reverses west xmin=-2800, never
#     falls yend=288),
#   kind 19 on CatchMesh (rest_y=289 - the SECOND trimesh static generates
#     contacts; the ride-out lane is collidable),
#   kind 22 hull staircase-tread rest (rest_y=1890 - elevated imported
#     geometry, asleep),
#   OBSERVATION 7 control (deep spawn BELOW the floor: contacts_ever=false,
#     yend=-31401 - the silent fall-through failure mode),
#   OBSERVATION 7 policy (the SAME spawn through the seam guard: refused,
#     reflowed to y=500, rests at 290 - refuse/reflow, never fall-through),
#   element-wise double-run identity over the WHOLE battery
#   (rigid_states_equal - the trimesh side table compares element-wise)
# - with the wasip1 leg BYTE-IDENTICAL to the native one (pure computation:
# no clock, no filesystem, no argv; the minimal WASI shim runner
# scripts/run-wasm.js imports only fd_write + proc_exit).
#
# SHELL-SIDE CONTRACT LEGS (before the build):
#   F1 fixture determinism - scripts/gen-trimesh-demo-glb.py regenerates
#      glb_terrain_data.blood and the bytes must be IDENTICAL (the generator
#      is deterministic pure computation; the fixture is GENERATED - this
#      proves the checked-in bytes are exactly the generator's output; a
#      divergence restores the original and fails).
#   F2 oracle grep contract - the demo source re-hardcodes the generator's
#      oracle literals as TMD_EXP_* (the shell-side grep contract); each
#      literal payload must match the fixture's TMD_ORACLE_* copy
#      element-wise (drift between fixture and demo witnesses fires here).
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FIXTURE=experiments/trimesh-demo/glb_terrain_data.blood
DEMO_SRC=experiments/trimesh-demo/main.blood

# ---- F1: fixture regeneration determinism ---------------------------------
# Portable byte-identity via cmp (POSIX) — NOT `md5 -q` (macOS-only; CI runs
# ubuntu-latest where md5 does not exist). Regenerate, compare against the
# backup, restore + fail on divergence.
cp "$FIXTURE" "$WORK/fixture.bak"
python3 scripts/gen-trimesh-demo-glb.py > "$WORK/gen.log" 2>&1 || {
    echo "FAIL: fixture regeneration failed"; cat "$WORK/gen.log"; exit 1; }
grep -q "terrain: 22 triangles, winding contract verified" "$WORK/gen.log" || {
    echo "FAIL: generator terrain winding assertion did not verify"; exit 1; }
grep -q "catchment: 2 triangles, winding contract verified" "$WORK/gen.log" || {
    echo "FAIL: generator catchment winding assertion did not verify"; exit 1; }
if ! cmp -s "$FIXTURE" "$WORK/fixture.bak"; then
    cp "$WORK/fixture.bak" "$FIXTURE"
    echo "FAIL: fixture regeneration diverged from the checked-in bytes (original restored)"
    exit 1
fi
echo "fixture determinism: regeneration byte-identical"

# ---- F2: oracle grep contract (demo literals == fixture literals) ---------
for NAME in APEX TREAD1 WALLTOP FLOORC RISER2T RISER0B CATCHC; do
    FX=$(grep -m1 "pub const TMD_ORACLE_${NAME}:" "$FIXTURE" | sed -E 's/.*= \[(.*)\][[:space:]]*$/\1/')
    DM=$(grep -m1 "const TMD_EXP_${NAME}:" "$DEMO_SRC" | sed -E 's/.*= \[(.*)\][[:space:]]*$/\1/')
    [ -n "$FX" ] || { echo "FAIL: fixture oracle $NAME missing"; exit 1; }
    [ -n "$DM" ] || { echo "FAIL: demo oracle expectation $NAME missing"; exit 1; }
    [ "$FX" = "$DM" ] || {
        echo "FAIL: oracle $NAME drift: fixture [$FX] != demo [$DM]"
        exit 1; }
done
echo "oracle grep contract: all 7 literals match fixture element-wise"

# ---- native leg ------------------------------------------------------------
echo "building trimesh.demo ..."
blood build trimesh.demo.main --dev -o "$WORK/tmd-demo"

OUT=$("$WORK/tmd-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[tmd\] checks green" || { echo "FAIL: trimesh-demo checks not green"; exit 1; }

# Import shape: MEASURED 1 node / 2 records / 44+4 verts / 66+6 indices.
echo "$OUT" | grep -q "\[tmd\] import ok=true nodes=1 recs=2 v0=44 i0=66 v1=4 i1=6 ok=true" || { echo "FAIL: import shape witness failed"; exit 1; }
# Oracle: all seven element-wise exact.
echo "$OUT" | grep -q "\[tmd\] oracle apex=true tread1=true walltop=true floorc=true riser2t=true riser0b=true catchc=true ok=true" || { echo "FAIL: oracle vertex witness failed (imported mesh drifted from the generator's independent expectations?)"; exit 1; }
# Winding: floor triangle ny=1000 milli (CCW-from-playable-region survived).
echo "$OUT" | grep -q "\[tmd\] winding floor_ny=1000 ok=true" || { echo "FAIL: winding contract witness failed (an inverted face would read ny<=0)"; exit 1; }
# Trimesh build: counts + seam fidelity + exact AABB.
echo "$OUT" | grep -q "\[tmd\] trimesh t0_counts=true verts_match=true aabb_exact=true ok=true" || { echo "FAIL: trimesh build witness failed"; exit 1; }
# Kind 19: sphere floor rest (MEASURED rest_y=489 - radius 0.5 - slop band).
echo "$OUT" | grep -q "\[tmd\] sphere_floor contact=true rest_y=489 sleep=true ok=true" || { echo "FAIL: kind-19 sphere floor-rest witness failed"; exit 1; }
# Kind 20: valley containment (MEASURED rest (0, 290), max_ax=0, min_y=289).
echo "$OUT" | grep -q "\[tmd\] box_valley contact=true rest_x=0 rest_y=290 max_ax=0 min_y=289 sleep=true ok=true" || { echo "FAIL: kind-20 valley containment witness failed (walls leaked or floor tunneled?)"; exit 1; }
# Kind 21: ridge slide + staircase block (MEASURED milestone 951 past the
# slope base; blocked at 4211 - the staircase barrier; xmin -2800 no reversal;
# yend 288 never fell).
echo "$OUT" | grep -q "\[tmd\] capsule_ridge contact=true x_ms=951 xend=4211 yend=288 xmin=-2800 ok=true" || { echo "FAIL: kind-21 ridge-slide witness diverged from the measured baseline"; exit 1; }
# Kind 19 on CatchMesh: the second static generates contacts (MEASURED 289).
echo "$OUT" | grep -q "\[tmd\] catch_rest contact=true rest_y=289 sleep=true ok=true" || { echo "FAIL: CatchMesh rest witness failed (the second trimesh static inert?)"; exit 1; }
# Kind 22: hull staircase-tread rest (MEASURED 1890 - tread 1.5 + half 0.4 - slop).
echo "$OUT" | grep -q "\[tmd\] hull_stairs contact=true rest_y=1890 sleep=true ok=true" || { echo "FAIL: kind-22 hull staircase witness failed"; exit 1; }
# Observation 7 CONTROL: the unchecked deep spawn falls through silently.
echo "$OUT" | grep -q "\[tmd\] deep_control contacts_ever=false yend=-31401 fell=true ok=true" || { echo "FAIL: deep-spawn control diverged from the documented failure mode"; exit 1; }
# Observation 7 POLICY: the guarded spawn is refused + reflowed + rests.
echo "$OUT" | grep -q "\[tmd\] deep_reflow refused=true reflow_y=500 rest_y=290 sleep=true ok=true" || { echo "FAIL: deep-spawn refuse/reflow witness failed (the seam let a deep spawn through?)"; exit 1; }
# Determinism tooth: element-wise double-run identity over the whole battery.
echo "$OUT" | grep -q "\[tmd\] dual=true" || { echo "FAIL: double-run identity failed"; exit 1; }

# ---- wasip1 leg (byte-identical stdout required) ---------------------------
echo "building trimesh.demo (wasm32-wasip1) ..."
blood build trimesh.demo.main --target wasm32-wasip1 -o "$WORK/tmd.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/tmd.wasm")
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT" | grep -q "\[tmd\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[tmd\] dual=true" || { echo "FAIL: wasip1 double-run identity failed"; exit 1; }

echo "trimesh-demo check: fixture determinism + oracle grep contract + native + wasip1 all green (importer auto-wiring seam proven end-to-end: GLB -> GltfMeshRec -> TrimeshMesh -> rigid statics -> kinds 19/20/21/22 contacts + observation-7 deep-spawn refuse/reflow)"