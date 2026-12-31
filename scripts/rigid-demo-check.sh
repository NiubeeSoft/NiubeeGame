#!/bin/sh
# Headless contract check for the rigid-demo showcase (Arc B consumer proof):
# builds twice (native + wasip1 dual, rb-demo precedent) and requires the
# in-binary witness contract - bounce apex band, closed-form 1D collision
# velocities with momentum drift, stack settle-to-frozen-sleep, elastic
# conservation drift bounds, element-wise double-run identity, snapshot
# replay identity, AND the Arc B deepening box witnesses (box bounce apex
# band, closed-form box-box collision, box-stack settle-to-frozen-sleep,
# five-box warm-start tower settling economics + containment) - PLUS the
# B6 CCD witness (500 m/s box bullet into a 0.1-thick wall: pre-fix this sat
# in the clean-jump-over tunneling region; post-fix contained, contact
# registered, substep gate at cap) -
# PLUS the B7 joint witnesses (hinge swing: period band vs the small-angle
# reference + anchor containment + energy-never-gains; distance chain: total
# stretch containment + bottom-box height band) -
# PLUS the B8/B9 witnesses (capsule roll: closed-form rolling-state coupling;
# capsule drop: settle-to-frozen-sleep + slop-band penetration; capsule corner:
# per-step containment; removal: mid-world removal leaves unrelated trajectories
# element-wise identical to a control world) -
# PLUS the B10 kinematic witnesses (kin_carry: platform carries rider to
# co-motion then parks - momentum slide + friction stop; kin_rotate: spinning
# platform's OMEGA x r drive couples a rider tangentially + analytic-yaw
# oracle; kin_infinite: dynamic impact leaves a MOVING kinematic platform AND
# a zero-velocity floater element-wise identical to a control world, floater
# bit-still against gravity, closed-form ball bounce) -
# PLUS the B12 island witnesses (island_wake: a struck 4-box stack's WHOLE
# island wakes in ONE step - awake_in_one_step=4, the gradual per-hop wake
# closed; removal_floater: removing a sleeping stack's bottom box wakes the
# floater which falls dy<0 to the ground - the sticky-sleep consequence closed
# - while an unrelated far-away island stays bit-frozen) -
# PLUS the B13 joint-expansion witnesses (spring_stretch: a spring distance
# joint settles to the DISCRETE equilibrium stretch with bounded energy;
# hinge_limits: a limited pendulum's kernel angle contained every step with the
# bound genuinely reached and impacts dissipating; motor_spin: a zero-g hinge
# motor converges to its target with bounded acceleration under the world-hinge
# sign convention; motor_hold: a gravity-loaded motor at target 0 holds the body
# frozen - no creep, no oscillation) -
# PLUS the B15 reduced-budget block-solver witness (block_tower_reduced:
# the five-box tower at vel_budget=8 settling within 30 ticks - the block
# solver's headline economics) -
# PLUS the B14 persistence witness (persist_retention: the bounce scene's
# cache records outlive the contact gaps - the idle counter reaches the
# hysteresis window and recontacts within it find the carry available;
# pre-B14 the cache was empty at every recontact) -
# PLUS the R132 island-sleep witness (island_sleep_unit: the settled stack's
# WHOLE island enters sleep on ONE tick under the shipped gated policy -
# unit=true, the B12 deadlock's closure face - and the disturbed re-settle
# pays single-digit wake events vs the per-body churn class the fixed suite
# pins at 17) -
# PLUS the R133 merged-block witness (merged_chain: the loaded ground chain at
# velocity budget 8 settling with bounded iteration economics - the joint rows
# folded INTO the block system co-converge the contact+joint island; the
# pre-merge two-lane solver spent ~77 iterations at this budget vs the merged
# ~44 the contract pins via ok=true) -
# PLUS the R134 merged-hinge witness (hinge_contact: the drawbridge-on-post
# scene at velocity budget 8 settling with bounded iteration economics - the
# hinge point-to-point rows folded INTO the block system co-converge the
# coincidence+contact squeeze in one assembly per body; the pre-merge two-lane
# solver spent ~66 iterations at this budget vs the merged ~27 the contract
# pins via ok=true) -
# PLUS the R135 merged-angular witness (merged_angular: two boxes hinged at
# their shared face dropped onto the ground with a perpendicular spin kick -
# the hinge angular rows folded INTO the block's coupled assembly, exercising
# the angular-angular coupling over shared endpoints AND the phase-ordering
# shift the merge introduces; R135 pinned the friction-ordering transient class,
# and R16 CLOSED its residue at the source with phase 3b - post-friction block
# re-convergence: MEASURED settle 14 / iters 661 / perp 14 micro-rad/s vs the
# pre-fix premium settle 16 / iters 923 / perp 34 milli; the re-based contract
# bands pin the closure so a phase-3b revert fires them) -
# PLUS the R138 posload witness (posload_collapse: the five-box exact-contact
# column's settled penetration profile under the box-lane position-projection
# split - undamped cyclic projection + the state-invariant early exit;
# MEASURED at the R20-shipped RIGID_POS_BETA_BOX=1.0 worst 10 / bottom 10 /
# top 10 milli (every contact lands AT slop itself) vs the superseded 0.6
# factor's 12/12/10 and the pre-R138 damped worst ~15 / bottom 18 / top 12;
# the ok band pins the collapse class - worst <= slop + 5 milli, bottom
# within 4 milli of top - so a damped-factor revert fires it) -
# PLUS the R139 deep-jittered-stack stability witness (deepjitter_stack: the
# stability class's canonical scatter seed 91004 - a nine-box deep-jittered
# column in the prop suite's exact builder regime; pre-R139 this seed TOPPLED
# via the yawed interface's asymmetric first-4 manifold retention (~5 units of
# lateral scatter, debris-settle at tick 183); the stride-2 alternating-vertex
# retention closes the class at its source - MEASURED settle 26 / max tilt 16 /
# max lateral 6 milli; the ok band pins the containment - settle <= 60,
# tilt/lateral <= 50 milli - so a retention revert fires it) -
# PLUS the R20 posload-deep witness (posload_deep: the sixteen-box exact-
# contact column - the full-magnitude landing's discriminator scene; the
# five-box class cannot separate beta_box=0.6 from 1.0, the 16-box column
# does: MEASURED worst 29 milli at 0.6 vs 18 at 1.0 (40 at the pre-R138
# damped baseline); R20 recorded the 1.0 profile's 18 -> 10 residual gradient
# and R21's depth-adaptive box budget (island-depth curve floor 8 / step 6 /
# cap 64) FLATTENS it - MEASURED worst 10 / bottom 10 / top 10 milli,
# GRADIENT ZERO, every contact AT slop itself; the ok band carries the R21
# tightening (worst <= slop + 3 milli, bottom within 2 milli of top) so BOTH
# a factor revert to 0.6 AND a depth-adaptive revert fire it; the dedicated
# grep contract below pins the flat profile's exact printed values as the
# gradient-closure face) -
# PLUS the R22 joint-lane sleep witness (joint_sleep: the hanging chain is
# PURELY JOINTED - no contacts - so pre-R22 the contact-gated sleep
# qualification kept it awake forever despite converging to EXACTLY zero
# velocity; the joint lane closes the gap-list #1 item. MEASURED: the whole
# island falls asleep as a UNIT at tick 8 - first-sleeper == all-sleepers, the
# wait-for-all gate passing together - and then freezes bit-stably over 30
# further ticks; the ok band pins unit=true + frozen=true so a joint-lane
# revert (chain never sleeps) fires it).
# PLUS the R23 joint-deep witness (jointdeep_kick: a depth-14 hanging chain
# impulse-kicked after its R22 sleep - the active deep chain whose awake drift
# equilibrium the joint-lane budget governs. The forced-16 control reproduces
# R21's table EXACTLY (base_milli=313, top joint 23); the depth-adaptive
# default resolves the component (depth 14) to 52 passes and closes the drift
# gradient to adaptive_milli=94 (3.3x tighter, top joint 6 milli) while
# spending the full resolved budget (jpass=52 - the fixed-point exit never
# fires mid-transient). The exact-value contract below pins both printed
# figures so a budget-scheme revert (adaptive back to 313) AND a
# floor/step/cap revert (jpass back to 16) fire it) -
# PLUS the R25 sphere-chain sleep witness (spherechain_sleep: a depth-10
# sphere-jointed chain that NEVER slept pre-R25 - the sequential phase-4
# lane left a ~60-milli steady creep above the sleep floor at that depth;
# the sphere-joint-gated depth-adaptive velocity budget converges the lane
# and the chain unit-sleeps through the EXISTING R22 joint lane. MEASURED:
# settled_at=8, stretch_milli=43 (176 -> 43, 4.1x), frozen=true. A
# velocity-raise revert fires the contract) -
# PLUS the R26 box-chain drift witness (boxchain_drift: the awake drift-
# equilibrium closure of the disturbed box chain - the gap-list #1 post-
# R145. The SAME d14 chain as jointdeep_kick run over its FULL settling
# timescale: the class does NOT re-sleep inside the legacy 500-tick window -
# the integrator carries no linear-damping lane, so the kick's swing energy
# decays only through the constraint solver's numerical dissipation (MEASURED:
# mechanical energy monotone-decaying, zero sign reversals; the residual
# stretch stays at the slop-deadband compliance floor throughout). MEASURED:
# settled_at=3170, peak_milli=11 (amplitude-independent stiff-rod containment),
# final_milli=11, frozen=true. A factor revert (94 milli), a sleep-criterion
# break, or an energy injection fires the contract - the lin_damp re-entry
# ticket lives on the R26 stage banner) -
# PLUS the R27 lin_damp lane witness (boxchain_damped: the disturbed chain's
# physical dissipation path - the R26 re-entry ticket's landing. The SAME d14
# chain as boxchain_drift with lin_damp = 1.0 stamped on every body: the
# re-sleep lands INSIDE the legacy 500-tick consumer window (MEASURED
# settled_at=349 vs the undamped 3170 - a 9.1x acceleration) with the
# amplitude-independent stiff-rod containment unchanged (peak_milli=11 at
# EVERY damping value - the lane touches no solver arithmetic). A lane revert
# (undamped 3170 > 500) or a factor revert (94 milli) fires the contract) -
# PLUS the R28 warm-start economic-baseline witness (warm_econ: the d14 kick
# chain's COLD-START iteration economics, R30 RE-BASED. The R28 baseline
# pinned the PRE-direct-solve regime: velocity-lane total 38262 with 478 of
# 500 ticks capped at the full 80-iteration budget (95.6% - the propagation-
# rate-limited deep-chain class), joint-position-lane total 22922. R30's
# tridiagonal direct solver collapsed the velocity lane: MEASURED over the
# SAME 500 ticks - vel_total 1456 (26.3x), capped 0, jpos_total 22482 (the
# position lane untouched - the shift is the trajectory feeding it). The exact
# values pin the post-R30 baseline so any scheme shifting the deep-chain
# economics fires the contract) -
# PLUS the R30 velocity-loop convergence-collapse witness (velcorr_probe: the
# d14 kick chain under the gated observer lane - the RE-BASE of the R29
# early-exit economics probe, the gap-list #1 post-R149 landing). The R29
# version pinned the PLATEAU: 478 capped ticks whose final-pass corrections
# spanned 1.47e-4 .. 6.98e-4 m/s (the ~0.96/pass sequential-diffusion tail),
# with the viability-boundary pin (min corr > 1e-4) documenting that no
# residual-gated early exit could fire without shifting the answer. R30 landed
# the lever R149 PART 2(d) recorded - the one-shot tridiagonal direct solve of
# the pure-chain component's radial rows - and the viability pin FIRED BY
# DESIGN. MEASURED over the SAME 500-tick schedule: capped=0, max_viters=3,
# final-pass correction 0.0 on EVERY tick (the final pass is a pure no-op -
# the plateau is gone; the early-exit question moots itself: the loop
# converges inside any sane budget and the existing no-op exit collects the
# surplus). The ok band pins the collapse so a revert to the geometric tail
# fires the contract) -
# NOTE the R134 motor_hold shape change: the terminal linear velocity is now
# printed in MICRO units (vmic=) as a bounded residual - the merged block
# lands the coincidence rows Tikhonov-regularized instead of the sequential
# lane's bit-exact landing (the physical no-creep hold is unchanged: drift
# band + wz=0 exact). R135: the residual improved 22 -> 16 micro-units (the
# angular co-solve absorbs part of the coincidence correction) -
# with the wasip1 leg BYTE-IDENTICAL to the native one
# (pure computation: no clock, no filesystem, no argv; the minimal WASI shim
# runner scripts/run-wasm.js imports only fd_write + proc_exit). Exits
# non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building rigid.demo ..."
blood build rigid.demo.main --dev -o "$WORK/rigid-demo"

OUT=$("$WORK/rigid-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[rigid\] checks green" || { echo "FAIL: rigid-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] bounce apex=[0-9]\+ ok=true" || { echo "FAIL: bounce apex outside band"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] collision v1=[0-9]\+ v2=[0-9]\+ mom_drift=[0-9]\+ ok=true" || { echo "FAIL: closed-form collision witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] stack settled_at=[1-9][0-9]* frozen=true ok=true" || { echo "FAIL: stack did not settle to frozen sleep"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] conservation mom_drift=[0-9]\+ ke_drift=[0-9]\+ ok=true" || { echo "FAIL: conservation drift out of bounds"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] box_bounce apex=[0-9]\+ ok=true" || { echo "FAIL: box bounce apex outside band"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] box_collision v1=[0-9]\+ v2=[0-9]\+ mom_drift=[0-9]\+ ok=true" || { echo "FAIL: closed-form box-box collision witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] box_stack settled_at=[1-9][0-9]* frozen=true ok=true" || { echo "FAIL: box stack did not settle to frozen sleep"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] box_tower_warm settled_at=[1-9][0-9]* pen=[0-9]\+ iters=[0-9]\+ frozen=true ok=true" || { echo "FAIL: warm-start tower witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] persist_retention max_idle=[1-9][0-9]* recontact_carry_milli=[1-9][0-9]* cycles=[1-9][0-9]* ok=true" || { echo "FAIL: persistence retention witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] block_tower_reduced settled_at=[1-9][0-9]* pen=[0-9]\+ iters=[0-9]\+ frozen=true ok=true" || { echo "FAIL: reduced-budget block tower witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] ccd_bullet v=500000 contained=true contacts=true nsub=[0-9]\+ final_x=[0-9]\+ ok=true" || { echo "FAIL: CCD bullet witness failed (tunneling not contained?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] hinge_swing period=[0-9]\+ anchor_err=[0-9]\+ e_gain=[0-9]\+ e_loss=[0-9]\+ ok=true" || { echo "FAIL: hinge swing witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] distance_chain stretch=[0-9]\+ bottom_y=[0-9]\+ ok=true" || { echo "FAIL: distance chain witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] joint_sleep first=[1-9][0-9]* unit=true all=[1-9][0-9]* frozen=true ok=true" || { echo "FAIL: R22 joint-lane sleep witness failed (purely-jointed island not unit-sleeping/frozen?)"; exit 1; }
# R23/R24 gradient-closure contract (R32 RE-BASE of the exact figures): the
# depth-adaptive joint budget closes the kicked deep chain's drift gradient,
# under the R24 factor split - the exact printed values are the witness. R23
# (damped beta=0.2): 313 -> 94 milli at the resolved 52-pass budget. R24
# (RIGID_JOINT_POS_BETA_BOX=1.0): the FACTOR tightens BOTH faces - forced-16
# control 313 -> 31 milli, adaptive 94 -> 11 milli, top joint 6 -> 0
# (converged into the slop deadband), jpass 52 -> 50. R30 (the tridiagonal
# direct solver converges the velocity lane exactly per substep): the
# trajectory feeding the position lane shifts slightly - MEASURED forced-16
# control 31 -> 29 milli, jpass 50 -> 49; adaptive_milli=11 and top_milli=0
# UNCHANGED (the amplitude-independent containment face holds). R32 (the
# position-lane direct solver collapses BOTH faces - the gate does not read
# the budget, so the forced-16 control takes the direct lane too): MEASURED
# base_milli 29 -> 0, adaptive_milli 11 -> 0, top_milli=0 UNCHANGED, jpass
# 49 -> 2 (the one-shot + Newton-residue-exit regime). The ok band pins the
# collapse (both faces < 2 milli + the pass ceiling with work-completion), so
# a factor revert to 0.2 returns 313/94 and fails this; a budget-scheme revert
# returns adaptive_milli=313; a direct-solve revert returns the 29/11/49 pair
# and fails it.
echo "$OUT" | grep -q "\[rigid\] jointdeep_kick base_milli=0 adaptive_milli=0 top_milli=0 jpass=2 ok=true" || { echo "FAIL: R23/R24/R32 joint-deep witness failed (deep-chain collapse not closing?)"; exit 1; }
# R25 sphere-chain sleep contract: the depth-10 sphere-jointed chain now
# UNIT-SLEEPS through the sphere-joint-gated depth-adaptive velocity budget
# (pre-R25 it NEVER slept - the sequential phase-4 Gauss-Seidel lane left a
# ~60-milli steady creep above the 50-milli sleep floor at that depth, zero
# sign flips: a dynamic equilibrium, not oscillation). MEASURED: settled_at=8
# (the box chain's tick), stretch_milli=42 (the damped-creep 176 tightened
# 4.2x - the sleep preempts the creep), frozen=true. A velocity-raise revert
# returns the never-sleep regime (settled_at=0, ok=false) and fails this; the
# stretch band (>20/<60 milli) fires on both a revert (176) and an
# over-tightening anomaly. R31 SHIFT (justified): the sphere-joint direct-solve
# extension lands the exact solution instead of the GS approximation - the peak
# shifts 43 -> 42 milli (the Tikhonov floor vs the deadband landing; the settle
# tick is UNCHANGED at 8, the fixed-point-unchanged criterion). The grep below
# carries a RANGE so the 1-milli numerical shift does not fire it; the in-binary
# ok band (>20/<60 milli) is the teeth.
echo "$OUT" | grep -q "\[rigid\] spherechain_sleep settled_at=[1-9][0-9]* stretch_milli=[0-9]\+ frozen=true ok=true" || { echo "FAIL: R25 sphere-chain sleep witness failed (velocity-budget raise not converging the sphere lane?)"; exit 1; }
# R31 sphere-direct-solve convergence contract: the gap-list #1 closure's
# ECONOMICS face (the sphere-joint direct-solve extension). The SAME depth-10
# sphere chain as spherechain_sleep, reporting the velocity-lane ITERATION
# COLLAPSE: the pre-R31 sequential phase-4 lane ran the full 208-pass
# depth-adaptive budget at this depth (MEASURED vi_max 208); the R31 tridiagonal
# Thomas direct solve collapses it to the one-shot + no-op-exit regime -
# MEASURED vi_max=3 (a 69x ceiling collapse), settled_at=8 (UNCHANGED), peak
# mill=42 (the 43 -> 42 fixed-point shift). The exact-value pins (vi_max=3,
# settled_at=8, peak_milli=42) carry the warm_econ/jointdeep discipline: a
# phase-4 revert returns vi_max=208 + ok=false and fails this; a fixed-point
# shift (peak_milli != 42) or a settle-tick change fires it too.
echo "$OUT" | grep -q "\[rigid\] spheredirect_converge vi_max=3 vi_budget=208 vi_total=[0-9]\+ settled_at=8 peak_milli=42 frozen=true ok=true" || { echo "FAIL: R31 sphere-direct convergence witness failed (direct-solve iteration collapse not landing?)"; exit 1; }
# R33 hinge-chain banded-direct convergence contract: the gap-list #1 post-
# R152 closure's ECONOMICS face (the next structural class physposlane ranked -
# hinge coincidence + angular rows are wider than tridiagonal; p2p + angular
# rows need banded LDL^T, not Thomas). The depth-14 hanging HINGE chain
# (jointdeep geometry joined by hinges, airborne), kicked at window tick 30:
# the pre-R33 velocity lane ran the 80-pass cap EVERY TICK through the
# sustained swing (MEASURED final-pass corrections 83-695 micro - the
# R149/R150 distance-chain plateau band; the swing's long-wavelength string
# modes diffusing one hop per GS pass); the R33 banded Cholesky direct solve
# of the component's five-row-per-hinge system collapses it to the one-shot +
# no-op-exit regime - MEASURED vi_max=5 (a 16x ceiling collapse), vi_total
# 1918 over 500 ticks vs the 40000 the cap regime carried (a 20.8x total
# collapse), capped=0, peak anchor 0 milli (the fixed-point-unchanged
# criterion: the exact solve lands the SAME system's equilibrium). The chain
# does NOT sleep inside the window (the airborne swing carries no damping
# lane - the R26 drift class's timescale), so the witness pins the ITERATION
# COLLAPSE + containment, not a settle claim. The exact-value pins (vi_max=5,
# capped=0, anchor_milli=0) carry the warm_econ/jointdeep discipline: a solver
# revert returns vi_max=80 + capped=500 + ok=false and fails this; a
# factorization break (application sign / pivot guard) fires the anchor band
# or the determinism twin too.
echo "$OUT" | grep -q "\[rigid\] hingechain_converge vi_max=5 vi_total=[0-9]\+ capped=0 anchor_milli=0 ok=true" || { echo "FAIL: R33 hinge-chain convergence witness failed (banded-direct iteration collapse not landing?)"; exit 1; }
# R26 box-chain drift contract: the kicked d14 chain RE-SLEEPS past the legacy
# 500-tick window (MEASURED settled_at=3170 - the undamped-pendulum timescale:
# no linear-damping lane exists, the swing decays via the constraint solver's
# numerical dissipation only) with the amplitude-independent stiff-rod
# containment holding (peak_milli=11, final_milli=11 - the residual stays at
# the slop-deadband floor; a RIGID_JOINT_POS_BETA_BOX revert to 0.2 returns
# 94 milli and fails this; a sleep-criterion break or an energy injection
# that stalls the decay returns settled_at=0 and fails it too).
# R32 SHIFT (justified): the position-lane direct solver's exact landing
# collapses the residual into the micro-milli floor - MEASURED peak/final
# 11 -> 0 milli, re-sleep 2639 -> 2638 (a one-tick shift inside the band; the
# dissipation-profile change the R30 note named, extended). The range greps
# carry the shape; the in-binary ok band (both faces < 2 milli) is the teeth -
# a direct-solve revert returns 11 milli and fails it.
echo "$OUT" | grep -q "\[rigid\] boxchain_drift settled_at=[1-9][0-9]* peak_milli=[0-9]\+ final_milli=[0-9]\+ frozen=true ok=true" || { echo "FAIL: R26 box-chain drift witness failed (bounded re-sleep / containment not closing?)"; exit 1; }
# R27 box-chain damped contract: the kicked d14 chain with lin_damp = 1.0
# (the recommended typical value) RE-SLEEPS INSIDE the legacy 500-tick
# consumer window (MEASURED settled_at=349 - the undamped class needs 3170;
# the physical dissipation path replaces the constraint solver's slow
# numerical decay) with the amplitude-independent stiff-rod containment
# holding (peak_milli=11, final_milli=11 - damping-INDEPENDENT, measured at
# EVERY sweep value). A lane revert returns settled_at=3170 (> 500, ok=false)
# and fails this; a sleep-criterion break or an energy injection that stalls
# the decay returns settled_at=0 and fails it too.
# R32 SHIFT (justified): as in boxchain_drift - MEASURED peak/final 11 -> 0
# milli, re-sleep 345 -> 344 (a one-tick shift inside the consumer window).
# The range greps carry the shape; the in-binary ok band (both faces < 2
# milli) is the teeth - a direct-solve revert returns 11 milli and fails it.
echo "$OUT" | grep -q "\[rigid\] boxchain_damped settled_at=[1-9][0-9]* peak_milli=[0-9]\+ final_milli=[0-9]\+ frozen=true ok=true" || { echo "FAIL: R27 box-chain damped witness failed (in-window re-sleep / containment not closing?)"; exit 1; }
# R28 warm-start economic-baseline contract (R30 RE-BASE; R32 RE-BASE): the
# d14 kick chain's COLD-START iteration economics. The R28 baseline pinned the
# PRE-direct-solve regime (vel_total=38262, jpos_total=22922, capped=478 - the
# 95.6%-capped propagation-rate-limited deep-chain class). R30's tridiagonal
# direct solver collapsed the velocity lane: MEASURED over the SAME 500-tick
# window - vel_total=1456 (26.3x collapse), capped=0, jpos_total=22482 (the
# position lane UNTOUCHED). R32's position-lane direct solver collapsed the
# position lane - the last remaining sequential tail once the velocity lane
# fell (the re-measurement showed it carrying a real budget-dependent load,
# the 503 -> 11 milli sweep the R30 PART 2(c) assessment missed): MEASURED
# jpos_total=978 (23x collapse; the one-shot + Newton-residue-exit regime),
# vel_total=1456 UNCHANGED (the velocity lane is untouched - the two lanes'
# skip maps are disjoint), capped=0 UNCHANGED. The exact values pin the post-
# R32 baseline: any scheme that shifts the deep-chain economics fires this
# contract and forces the re-evaluation with the new mechanism (the R28
# discipline carried forward); a direct-solve revert returns 22482 and fails it.
echo "$OUT" | grep -q "\[rigid\] warm_econ vel_total=1456 jpos_total=978 capped=0 ok=true" || { echo "FAIL: R28/R30/R32 economic baseline witness failed (deep-chain iteration economics shifted?)"; exit 1; }
# R30 velocity-loop convergence-collapse contract (the RE-BASE of the R29
# early-exit economics probe): the d14 kick chain under the gated observer
# lane. The R29 version pinned the PLATEAU (capped=478, final-pass corrections
# 1.47e-4 .. 6.98e-4 m/s - the ~0.96/pass sequential-diffusion tail) with the
# viability-boundary pin (min corr > 1e-4) documenting that no residual-gated
# early exit could fire without shifting the answer. R30 landed the lever R149
# PART 2(d) recorded - the one-shot tridiagonal direct solve of the pure-chain
# component's radial rows (phase-2a head, gated, fail-closed) - and the
# viability pin FIRED BY DESIGN (the expected re-evaluation event). MEASURED
# over the SAME 500-tick schedule: capped=0 exactly, max_viters=3 (the exact
# solve + the Tikhonov-residue collection + the no-op exit), final-pass
# correction 0.0 on EVERY tick (the final pass is a pure no-op - the plateau
# is gone; the early-exit question moots itself). The grep pins capped=0 +
# the iteration ceiling + the deadband-scale correction bound (the in-binary
# ok band carries them), so a revert to the geometric tail (478/80/1e-4-scale)
# fires the contract.
echo "$OUT" | grep -q "\[rigid\] velcorr_probe capped=0 max_viters=[0-9]\+ corr_max_micro=[0-9]\+ ok=true" || { echo "FAIL: R30 velocity-loop convergence-collapse witness failed (deep-chain correction tail returned?)"; exit 1; }
# R32 position-lane direct-solve convergence contract (the gap-list #1
# closure's ECONOMICS face - the NEW successor pistri ranked highest): the d14
# kick chain reporting the POSITION-LANE iteration collapse. The pre-R32
# sequential projection ran the propagation-rate-limited profile (MEASURED
# jpos_total=22482 over 500 ticks, ceiling 49/tick, end-of-step stretch 11
# milli - the budget-dependent 503 -> 11 milli sweep the R30 PART 2(c)
# assessment missed as "flat at 6 milli"); the R32 tridiagonal Thomas direct
# solve collapses it to the one-shot + Newton-residue-exit regime - MEASURED
# jpos_total=978 (23x), ceiling 2/tick, end-of-step stretch 0 milli (the
# micro-milli Tikhonov floor - the exact solution instead of the geometric
# approximation, the R150 fixed-point criterion) - with the velocity lane
# UNTOUCHED (vi_max=3, the R150/R151 collapse holds). The in-binary ok band
# pins the collapse (jpos_total <= 2000 + the pass ceiling [2, 8] with work-
# completion + the stretch band + velocity neutrality), so a revert to the
# sequential lane returns 22482/49 and fails it; the grep below carries the
# printed figures' shape (the totals are exact-pinned by warm_econ above).
echo "$OUT" | grep -q "\[rigid\] poslane_direct jpos_total=[0-9]\+ jpass_max=[0-9]\+ end_milli=[0-9]\+ vi_max=[0-9]\+ woke=true ok=true" || { echo "FAIL: R32 position-lane convergence witness failed (position-lane iteration collapse not landing?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] merged_chain budget=8 settle=[1-9][0-9]* iters=[0-9]\+ stretch_m=[0-9]\+ ok=true" || { echo "FAIL: R133 merged-block reduced-budget chain witness failed (settle/iteration economics?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] capsule_roll vx=[0-9]\+ wz_abs=[0-9]\+ roll_res=[0-9]\+ drift=[0-9]\+ ok=true" || { echo "FAIL: capsule roll witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] capsule_drop settled_at=[1-9][0-9]* pen=[0-9]\+ frozen=true ok=true" || { echo "FAIL: capsule drop witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] capsule_corner escaped=false final_y=[0-9]\+ ok=true" || { echo "FAIL: capsule corner witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] removal removed=true contacted=true untouched=true ok=true" || { echo "FAIL: removal witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] kin_carry carry_vx=[0-9]\+ slip=[0-9]\+ stop_slide=[0-9]\+ stop_vx=[0-9]\+ ok=true" || { echo "FAIL: kinematic carry witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] kin_rotate omega_r=[0-9]\+ radial=[0-9]\+ yaw_err=[0-9]\+ ok=true" || { echo "FAIL: kinematic rotate witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] kin_infinite identical=true bounced=true ball_vx=[0-9]\+ floater_dy=0 ok=true" || { echo "FAIL: kinematic infinite-mass witness failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] island_wake settled_at=[1-9][0-9]* awake_in_one_step=4 ok=true" || { echo "FAIL: island wake witness failed (gradual wake not closed?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] removal_floater fell=true dy=-[0-9]\+ unrel_frozen=true ok=true" || { echo "FAIL: removal floater witness failed (sticky-sleep not closed?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] spring_stretch stretch=[0-9]\+ expect=[0-9]\+ e_gain=[0-9]\+ ok=true" || { echo "FAIL: spring witness failed (equilibrium/bounded-energy?)"; exit 1; }
# R24 factor-split shift (hinge_limits): the box-hinge limit-angle projection
# lane now reads RIGID_JOINT_POS_BETA_BOX=1.0, tightening the limited pendulum's
# containment - MEASURED max_theta 700 -> 699 milli (reaches 1 milli BELOW the
# 700 bound instead of exactly at it), at_bound 8 -> 5 (fewer limit engagements
# under the tighter containment), e_loss 7852 -> 7847. The bound is still
# genuinely reached (at_bound >= 1) and impacts still dissipate; the exact
# max_theta pins the tightened containment (a factor revert returns 700 and the
# 699 pin fails it).
echo "$OUT" | grep -q "\[rigid\] hinge_limits max_theta=699 at_bound=[1-9][0-9]* e_loss=[0-9]\+ ok=true" || { echo "FAIL: hinge limit witness failed (containment/non-vacuity?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] motor_spin conv=15 min_wz=-3000 final_wz=-2999 ok=true" || { echo "FAIL: motor spin-up witness failed (convergence/convention?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] motor_hold drift=[0-9]\+ wz=0 vmic=[0-9]\+ ok=true" || { echo "FAIL: motor hold witness failed (frozen-against-gravity?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] island_sleep_unit settled_at=[1-9][0-9]* unit=true wakes_post=[0-9]\+ resettled_at=[1-9][0-9]* ok=true" || { echo "FAIL: island-sleep unit witness failed (unit sleep / wake payoff?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] hinge_contact budget=8 settle=[1-9][0-9]* iters=[0-9]\+ anchor_err_m=[0-9]\+ ok=true" || { echo "FAIL: R134 merged-hinge reduced-budget witness failed (settle/iteration economics?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] merged_angular settle=[1-9][0-9]* iters=[0-9]\+ perp_micro=[0-9]\+ ok=true" || { echo "FAIL: R135 merged-angular witness failed (settle/iteration/perp-residual bands?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] posload_collapse settled_at=[1-9][0-9]* worst_milli=[0-9]\+ bot_milli=[0-9]\+ top_milli=[0-9]\+ ok=true" || { echo "FAIL: R138 posload witness failed (chain-compliance collapse bands?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] deepjitter_stack settled_at=[1-9][0-9]* tilt_milli=[0-9]\+ lat_milli=[0-9]\+ ok=true" || { echo "FAIL: R139 deep-jittered-stack stability witness failed (containment bands?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] posload_deep settled_at=[1-9][0-9]* worst_milli=[0-9]\+ bot_milli=[0-9]\+ top_milli=[0-9]\+ ok=true" || { echo "FAIL: R20 posload-deep witness failed (full-magnitude collapse bands?)"; exit 1; }
# R21 gradient-closure contract: the depth-adaptive box budget flattens the
# sixteen-box profile to slop EVERYWHERE - the exact printed values are the
# witness (a depth-adaptive revert returns worst_milli=18 bot_milli=18 and
# fails this; a factor revert to 0.6 returns 29/29 and fails it too).
echo "$OUT" | grep -q "\[rigid\] posload_deep settled_at=[1-9][0-9]* worst_milli=10 bot_milli=10 top_milli=10 ok=true" || { echo "FAIL: R21 posload-deep gradient-closure contract failed (depth-adaptive budget not closing the deep-column gradient?)"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] dual=true" || { echo "FAIL: double-run identity failed"; exit 1; }
echo "$OUT" | grep -q "\[rigid\] snapshot_replay=true" || { echo "FAIL: snapshot replay identity failed"; exit 1; }

# wasip1 dual-build leg (rb-demo template): byte-identical stdout required.
echo "building rigid.demo (wasm32-wasip1) ..."
blood build rigid.demo.main --target wasm32-wasip1 -o "$WORK/rigid.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/rigid.wasm")
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[rigid\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[rigid\] dual=true" || { echo "FAIL: wasip1 double-run identity failed"; exit 1; }

echo "rigid-demo check: native + wasip1 all green"
