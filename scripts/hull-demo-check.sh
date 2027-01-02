#!/bin/sh
# Headless contract check for the hull-demo showcase (Arc B consumer proof -
# the FIRST hull-consuming demo, validating the mesh-collision ladder
# end-to-end): builds twice (native + wasip1 dual, the rigid-demo precedent)
# and requires the in-binary witness contract -
#   kind 14 dynamic-hull ground rest (contact + slop-band rest + sleep),
#   kind 17 Case E sink-through fix (flag ON: rescued step 0, rest (0.9, 1.39),
#     asleep tick 7) vs the kind-12 flag-off sink control (final (1.39,
#     -18.86) at 120 - the documented single-point caveat class),
#   kind 18 Case C launch fix (flag ON: rest (0.7, 1.99), asleep tick 7, zero
#     step-0 torque) vs the kind-15 flag-off lateral-launch control (wz0
#     -0.053, x 2.30 by step 60, fallen y -7.80 by 119),
#   kind 11 sphere + kind 13 capsule hull-static rests,
#   kind 16 hull-on-hull-static rest (the mesh-collision arc's W3b wiring
#     wave - the first hull-vs-hull-static rung),
#   element-wise double-run identity over the whole battery (rigid_states_equal)
#   AND snapshot replay identity (ground-drop ballistic + contact regime) -
# with the wasip1 leg BYTE-IDENTICAL to the native one (pure computation: no
# clock, no filesystem, no argv; the minimal WASI shim runner scripts/run-wasm.js
# imports only fd_write + proc_exit). Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building hull.demo ..."
blood build hull.demo.main --dev -o "$WORK/hull-demo"

OUT=$("$WORK/hull-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[hull\] checks green" || { echo "FAIL: hull-demo checks not green"; exit 1; }
# Kind-14 ground rest: MEASURED rest_y=990 (center 0.99 = cube bottom vertex
# at pos.y - 1, equilibrium penetration ~ slop 0.01), contact + sleep.
echo "$OUT" | grep -q "\[hull\] hull_ground contact=true rest_y=990 sleep=true ok=true" || { echo "FAIL: kind-14 hull-ground rest witness failed"; exit 1; }
# Kind-17 Case E (flag ON): MEASURED rescued step 0, rest (900, 1390) milli
# (the W-MP2.1 sink-through fix), asleep tick 7 (the W2 closure's tick).
echo "$OUT" | grep -q "\[hull\] box_hull_mp rescued=true rest_x=900 rest_y=1390 sleep_at=7 ok=true" || { echo "FAIL: kind-17 Case E rest witness failed (sink-through fix not landing?)"; exit 1; }
# Kind-12 control (flag OFF): MEASURED final (1390, -18863) milli at 120 -
# the W12 baseline pin (the documented sink-through caveat class persists).
echo "$OUT" | grep -q "\[hull\] box_hull_sp_sink final_x=1390 final_y=-18863 ok=true" || { echo "FAIL: kind-12 sink control diverged from the documented baseline"; exit 1; }
# Kind-18 Case C (flag ON): MEASURED rest (700, 1989) milli, asleep tick 7,
# step-0 torque truncated to 0 (|wz0| < 1e-4 - the W-MP3 launch fix).
echo "$OUT" | grep -q "\[hull\] hull_aabb_mp rest_x=700 rest_y=1989 sleep_at=7 wz0=0 ok=true" || { echo "FAIL: kind-18 Case C rest witness failed (launch fix not landing?)"; exit 1; }
# Kind-15 control (flag OFF): MEASURED launch signature wz0=-53, x60=2300,
# y119=-7795 (the documented single-point lateral-launch caveat class).
echo "$OUT" | grep -q "\[hull\] hull_aabb_sp_launch wz0=-53 x60=2300 y119=-7795 ok=true" || { echo "FAIL: kind-15 launch control diverged from the documented baseline"; exit 1; }
# Kind-11 sphere rest: MEASURED 1489 milli (hull top 1.0 + radius 0.5 - slop
# band; the suite's kind-isolation band [1.465, 1.525] carries it).
echo "$OUT" | grep -q "\[hull\] sphere_hull rest_y=1489 sleep=true ok=true" || { echo "FAIL: kind-11 sphere hull-static rest witness failed"; exit 1; }
# Kind-13 capsule rest: MEASURED 1990 milli (hull top 1.0 + half-axis 0.5 +
# radius 0.5 - slop band).
echo "$OUT" | grep -q "\[hull\] capsule_hull rest_y=1990 sleep=true ok=true" || { echo "FAIL: kind-13 capsule hull-static rest witness failed"; exit 1; }
# Kind-16 hull-hull rest: MEASURED rest_y=1990 milli (hull static top 1.0 +
# dynamic hull bottom -1.0 - slop band; the kind-14 ground-rest parity at 990
# shifted by the static's height), asleep.
echo "$OUT" | grep -q "\[hull\] hull_hull rest_y=1990 sleep=true ok=true" || { echo "FAIL: kind-16 hull-hull rest witness failed"; exit 1; }
# Kind-23 hull-vs-dynamic-sphere stack (the 3D-physics pivot W4 first wave):
# MEASURED hull rest 990 milli (the kind-14 ground-rest parity), sphere rest
# 2480 milli (hull top ~1.99 + radius 0.5 - slop band), x drift 250 milli
# (the 0.25 drop column held), both asleep.
echo "$OUT" | grep -q "\[hull\] hull_dyn_sphere rest_hy=990 rest_sy=2480 sx=250 sleep=true ok=true" || { echo "FAIL: kind-23 hull-dyn-sphere stack witness failed"; exit 1; }
# Kind-24 hull-vs-dynamic-box stack (the 3D-physics pivot W4 second wave):
# MEASURED hull rest 990 milli (the kind-14 ground-rest parity), box rest
# 2480 milli (hull top ~1.99 + box half-extent 0.5 - slop band; the kind-23
# sphere-rest parity since both carry a 0.5 vertical extent), centered drop
# (bx=0 - the flat face-on-face landing holds the column), both asleep.
echo "$OUT" | grep -q "\[hull\] hull_dyn_box rest_hy=990 rest_by=2480 bx=0 sleep=true ok=true" || { echo "FAIL: kind-24 hull-dyn-box stack witness failed"; exit 1; }
# Kind-25 hull-vs-dynamic-capsule stack (the 3D-physics pivot W4 third wave,
# COMPLETING hull-vs-all-dynamic-primitives): MEASURED hull rest 990 milli
# (the kind-14 ground-rest parity), capsule rest 2980 milli (hull top ~1.99 +
# the capsule's vertical extent half 0.5 + radius 0.5 - slop band; the kind-
# 23/24 rest parities extended by the capsule's 1.0 vertical extent), centered
# drop (cx=0 - the cap-bottom-on-flat-face landing holds the column), both
# asleep.
echo "$OUT" | grep -q "\[hull\] hull_dyn_capsule rest_hy=990 rest_cy=2980 cx=0 sleep=true ok=true" || { echo "FAIL: kind-25 hull-dyn-capsule stack witness failed"; exit 1; }
# Determinism teeth: element-wise double-run identity + snapshot replay.
echo "$OUT" | grep -q "\[hull\] dual=true" || { echo "FAIL: double-run identity failed"; exit 1; }
echo "$OUT" | grep -q "\[hull\] snapshot_replay=true" || { echo "FAIL: snapshot replay identity failed"; exit 1; }

# wasip1 dual-build leg (rigid-demo template): byte-identical stdout required.
echo "building hull.demo (wasm32-wasip1) ..."
blood build hull.demo.main --target wasm32-wasip1 -o "$WORK/hull.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/hull.wasm")
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[hull\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[hull\] dual=true" || { echo "FAIL: wasip1 double-run identity failed"; exit 1; }

echo "hull-demo check: native + wasip1 all green"
