#!/bin/sh
# U2 route B (round 96) signed-off host depth lane - native end-to-end check.
#
# WHAT THIS VERIFIES (the signed-off surface added this round):
#   leg 1  workspace parse health (`blood check`).
#   leg 2  regression: demo3d still builds and renders through the EXISTING
#          FFI chain (NiubeeRender3d.nh_draw_mesh_3d -> nh3d_draw_mesh),
#          proving the additive C/Blood changes broke nothing.
#   leg 3  C-harness end-to-end on real hardware (test_host.c precedent):
#          compiles a harness against the host TU + render3d_common.c and
#          asserts - fail-closed probe BEFORE init (rc 0); signed-off probe
#          live after init + atlas upload (bit0); invalid-descriptor refusals
#          (nmesh=0, nmesh>limit, stream overflow, NULL pointer -> rc 1);
#          and the occlusion scene rendered through nh3d_draw_mesh_list_3d:
#          near red quad drawn FIRST (clear), far blue quad SECOND - only a
#          working depth buffer keeps the near quad visible at center (THE
#          TEETH: without depth testing the far quad would overwrite it).
#          Readback pixels asserted element-wise (BGRA), never folded hashes.
#          ROUND 98 EXTENSION (U2 sampleable-depth sign-off): cap bit1 must
#          report the depth texture sampleable, and the nh3d_depth_sample_3d
#          pass must make the depth content readable through the existing
#          composite/copy-pixels path - near-quad center depth STRICTLY
#          smaller than far-quad ring depth (absolute ordering teeth), both
#          inside (0,1), cleared background exactly 1.0.
#          ROUND 99 EXTENSION (U2 depth-readback sign-off): cap bit2 must
#          report CopySrc depth readback live, and nh3d_depth_readback_3d
#          must hand back EXACT f32 depths: (a) ordering near<far<bg still
#          holds, (b) PRECISION WITNESS - the f32 readback differs from the
#          8-bit BGRA round-trip at the near probe AND sits off the 8-bit
#          grid (rn*255 fractional), (c) every sample within [0,1],
#          background exactly 1.0, (d) refusal forms (max_samples=0 / NULL
#          out -> 0) and the truncation count form.
#          ROUND 100 EXTENSION (U2 GPU shadow map sign-off): cap bit3 must
#          report the light-POV shadow target live, nh3d_shadow_render_3d
#          must render the SAME occlusion scene from the documented light
#          convention (render3d_common.h: directional light L =
#          normalize(0.25,0.25,1) toward the light, eye L*24 -> origin,
#          ortho half 8 / near 8 / far 40, all C-fixed) into the independent
#          512x512 shadow target, and nh3d_shadow_readback_3d must hand back
#          exact f32 light-space depths against an INDEPENDENT closed-form
#          harness oracle: occluder texel matches its expected depth; the
#          shadow-center texel (-1,-1,-6 on the far plane - exact rational
#          displacement design) records the OCCLUDER's depth strictly below
#          the receiver's own depth there and below the lit-receiver texel;
#          background texel reads cleared 1.0 exactly; bounds + cleared-
#          fraction counter; refusal/truncation forms on both entries.
#          ROUND 102 EXTENSION (core-mediated depth-consuming post-FX - depth
#          fog): section M runs LAST (R101 neutrality convention). M1 re-renders
#          the occlusion scene, snapshots the pre-fog frame, reads back the
#          EXACT depths (R99 lane) and feeds them into an INDEPENDENT closed-form
#          oracle (fog_linearize: d = 2*zn*zf/((zn+zf) - z*(zf-zn)), the inverse
#          of the engine's GL-style mat4_perspective storing clip_z/w per the R99
#          finding; then the LINEAR ramp + premultiplied blend, parity with the
#          CPU-lane rplan_rasterize_fog model at density 1): the near probe
#          (d=2.000000, factor 0) must stay BYTE-IDENTICAL, the far probe
#          (d=6.000009, factor 0.750002) must shift toward the green fog color by
#          the closed-form amount from the snapshot's own bytes (pre (0,0,255) ->
#          post (0,191,64), tolerance 1 for UNORM rounding), and the cleared
#          background (depth exactly 1.0 -> d=zfar -> factor clamped 1) must be
#          PURE fog color exactly. M2 refusal battery (negative density /
#          near>=far / NaN density / NaN fog color / NULL fog_rgb / proj
#          near>=far / negative fog near -> rc 1) with an element-wise
#          two-snapshot compare proving the scene target is byte-identical.
#          M3 MONOTONICITY along a depth gradient: three concentric camera-facing
#          quads at view distances 2/5/8 (disjoint visible bands, probes
#          (32,32)/(47,32)/(50,32)), per-probe closed-form blend matches (f =
#          0.125/0.500/0.875, alpha preserved) AND the L1 fog shift is
#          non-decreasing with distance (measured 48/191/335, strictly
#          increasing). The fog WGSL/pipeline/blend shape was pre-verified on
#          real Metal via a standalone probe BEFORE shipping (abort-trap
#          discipline): module parse + blend-state pipeline + bind group +
#          loadOp=Load blend destination + f32 depth sample + closed-form byte
#          agreement, all green.
#          ROUND 103 EXTENSION (PCF soft shadows): section N runs LAST (R101/
#          R102 neutrality convention). N1 re-renders the J-section scene and
#          reads back the EXACT shadow-map depths; an INDEPENDENT closed-form
#          oracle (sh_uv + pcf_oracle: box average of the binary comparison over
#          the clamped (2r+1)^2 texel neighborhood, lit iff stored > rz - 0.002)
#          drives an oracle-selected probe scan along y=-0.75, z=-6. N2 measures
#          through nh3d_shadow_viz_pcf_3d (one call per probe): (a) MONOTONICITY
#          - a 5-point r=2 gradient (oracle 1.0/0.8/0.6/0.4/0.2 -> bytes
#          255/204/153/102/51, every byte matching the oracle within +-1 UNORM
#          rounding AND strictly decreasing - direction documented: increasing x
#          = lit -> shadow across the LEFT silhouette boundary; QUANTIZATION
#          NOTE: the occluder's edge projects to a VERTICAL texel-space line
#          (the light basis s has no world-Y component), so r=1 gives only 4
#          distinct levels {9,6,3,0}/9 and the 5-point gradient runs at r=2);
#          (b) CORE CONSISTENCY - deep-shadow / deep-lit extremes converge to
#          bytes 0 / 255 EXACTLY at r=1; (c) PENUMBRA TEETH - the penumbra
#          probe (x=-0.240) reads byte 85 = round(255*3/9) STRICTLY INTERMEDIATE
#          where the center-tap-only binary comparison gives 0 (the oracle's
#          center texel is occluded) - the softness is the kernel's doing;
#          (d) r=0 PARITY - the single center tap degenerates to the binary
#          result EXACTLY (the CPU precedent's radius-0 property); (e) r=2 sanity
#          at the penumbra (oracle 0.4 -> byte 102, still intermediate - the
#          kernel-size parameter demonstrably changes the result). N3 MAIN-
#          PIPELINE opt-in: knob ON draws through the lazy PCF pipeline variant
#          - deep-extreme pixels IDENTICAL to the binary frame (convergence),
#          the penumbra pixel DIFFERS (bin (0,0,255) vs pcf (0,0,170) - binary
#          says fully lit, PCF says 2/3) with the PCF B channel strictly
#          intermediate while the binary B channel is 0 or 255; knob OFF redraws
#          BYTE-IDENTICALLY to the first binary frame (neutrality witness). N4
#          refusal battery (set_pcf: enabled outside {0,1} / radius <0 / >2 /
#          NaN / inf; viz_pcf: radius forms / NULL probes / nprobes 0 and 17)
#          -> rc 1 with BEHAVIORAL no-mutation proofs (a refused radius leaves
#          the effective state unchanged - the next draw is byte-identical; a
#          refused viz leaves the scene target byte-identical to the pre-refusal
#          frame). Both new WGSL sources were pre-verified on real Metal via a
#          standalone probe BEFORE shipping (abort-trap discipline); the probe
#          ALSO caught the dedicated-quad-buffer fix (reusing the round-100 viz
#          buffer would write NULL when the binary viz pass had not run first).
#   leg 4  Blood-level end-to-end: a throwaway workspace (temp dir, zero repo
#          mutation) builds a mini package that drives the NiubeeDepth3d
#          service THROUGH the hd_ wrapper (host_depth.blood) - probe, batched
#          two-cube depth-tested draw, composite, readback, element-wise
#          occlusion asserts with self-calibrated tile colors. This is the
#          only leg that exercises Blood -> extern service -> C -> GPU ->
#          readback as one chain.
#          ROUND 98 EXTENSION: the same depth-sampling chain through
#          hd_depth_sampleable / hd_depth_sample with absolute near<far
#          depth-ordering asserts at probe pixels.
#          ROUND 99 EXTENSION: the same chain through
#          hd_depth_readback_available / hd_depth_readback with ordering,
#          bounds, projection-matched value and precision-witness asserts
#          (f32 readback vs the 8-bit round-trip byte).
#          ROUND 100 EXTENSION: the shadow chain through
#          hd_shadow_available / hd_shadow_render / hd_shadow_readback with
#          an independent closed-form light-convention oracle: texel identity
#          (shadow-center probe shares the occluder's light ray), occluder
#          depth matches the oracle, shadow-center depth strictly below the
#          receiver's own depth, lit-receiver depth matches the oracle,
#          cross-texel ordering, cleared background exactly 1.0, and the
#          max_samples=0 refusal form. PHASE B: the viz chain through
#          hd_shadow_viz - three cube-scene probes (shadow center / lit point
#          / near-cube self) with exact expected bytes 0 / 255 / 255 (the
#          self-probe is the bias witness), grayscale channels equal, and the
#          shadowed probe STRICTLY darker than the lit one. PHASE C: a gray
#          occluder cube joins the scene and the shadow map is rendered BEFORE
#          the main draw - dedicated pixels then pin the MAIN-PIPELINE
#          modulation: shadowed receiver pixel exact black, lit receiver pixel
#          the far tile's color, occluder self-pixel the slate tile's color
#          (bias witness), shadowed strictly darker than lit; every asserted
#          pixel of the R96-R99 sections stays byte-identical (the occluder's
#          shadow never touches them - verified by calibration).
#          POST-R100 EXTENSION (light unification/configurability): leg 3
#          gains sections K/L and leg 4 gains a configurability block AFTER
#          every pre-existing assert (neutrality by construction - the new
#          legs run last and nothing above them changes): K configures a
#          NON-DEFAULT rational-tilt light (1,0,1 normalized C-side; shadows
#          displace by dz*(1,0) - exact rational offsets again), proves the
#          refusal forms mutate NOTHING (element-wise two-snapshot compare of
#          the full 512x512 map), proves the INVALIDATION POLICY (successful
#          set clears the live map to all-lit), then renders a dedicated
#          wide-receiver scene from the new light POV and pins the shadow-
#          center probe on the PREDICTED texel via an independent closed-form
#          oracle for the new direction (same technique as the R100 leg); L
#          configures an ENLARGED ortho volume (12/8/60) and proves a deep
#          receiver at z=-30 (view distance ~52 > default far 40) clips under
#          the DEFAULT volume (texel reads cleared 1.0 exactly) but records
#          its oracle depth under the configured one (coverage witness: the
#          cleared-fraction counter strictly drops). Leg 4 mirrors the chain
#          through the hd_ wrappers (shape-gate + zero-length refusals,
#          element-wise no-mutation snapshot, invalidation, new-direction
#          oracle, default-restore via HD_SHADOW_LIGHT_DEF_* constants).
#          ROUND 102 EXTENSION (depth fog through the hd_ wrapper): a fog block
#          runs LAST (neutrality by construction). It re-draws the cube scene
#          fresh, snapshots the pre-fog frame, reads back the exact depths, and
#          drives hd_postfx_depth_fog (green fog, ramp [2,4] view distance,
#          density 1) - asserting the near cube's front-face pixel (distance 1.5,
#          factor 0) stays within tolerance 1 of its pre-fog bytes, the far
#          cube's front-face pixel (distance 3.5, factor 0.75) shifts toward the
#          fog color by the closed-form amount (exact readback depth fed into
#          fog_lin/fog_clamp01), the L1 shift ordering near <= far holds (two-
#          point monotonicity mirror; the gradient monotonicity lives in leg 3),
#          and the local refuse-before-FFI gates (negative density / near>=far /
#          short fog_rgb) all refuse closed. NaN refusal coverage lives in leg 3
#          (the authoritative numeric validation is C-side).
#          ROUND 103 EXTENSION (PCF soft shadows through the hd_ wrapper): a PCF
#          block runs LAST (neutrality by construction). It exercises the local
#          refuse-before-FFI gates (set_pcf: enabled outside {0,1} / radius <0 /
#          >2; viz_pcf: short probes / nprobes=0 / radius forms - NaN coverage
#          lives in leg 3), re-renders the cube scene's shadow map fresh, reads
#          back the exact depths, and runs a Blood-side oracle scan (pcf_expect,
#          mirroring the C harness's pcf_oracle) that finds the first
#          strictly-intermediate penumbra probe along (x, -0.5, -3.5) - measured
#          x=0.23, f=1/3 (the near cube's shadow boundary on the far cube's
#          front face is at x=0.25 by the rational displacement design). Then
#          hd_shadow_viz_pcf measures deep-shadow / deep-lit / penumbra probes:
#          EXACT convergence bytes 0 / 255, penumbra byte 85 = round(255*1/3)
#          matching the oracle (+-1) and strictly intermediate, and the
#          two-point monotonicity mirror lit(255) > pen(85) > shadowed(0). The
#          main-pipeline opt-in via hd_shadow_set_pcf: the deep-extreme pixels
#          (R100 Phase-C positions (53,16)/(20,55)) stay IDENTICAL between the
#          binary and PCF frames, the frame DIFFERS somewhere (framediff=105
#          bytes - the cube scene's shadow edges soften), and the knob-off
#          redraw is BYTE-IDENTICAL to the binary baseline (neutrality witness).
#          ROUND 104 EXTENSION (remaining hardcoded depth-state knobs - bias +
#          eye distance): section O runs LAST (R101/R102/R103 neutrality
#          convention). O1 BIAS BEHAVIOR on the J scene's MAIN binary pipeline:
#          the default-bias baseline frame A pins the R100 Phase-C witnesses
#          (shadowed black / lit blue tile / self-pixel lit); a LARGE bias
#          0.05 keeps the self-pixel witness lit (self-comparison headroom
#          GROWS) and the deep extremes exact, with the full-frame diff COUNTED
#          and printed (measured framediff=0 on this scene - the occluder-
#          receiver separation ~0.13 exceeds the 0.05 reference shift, so no
#          texel flips; honest reporting, not an assertion); bias 0.0 (unbiased)
#          MEASURABLY changes the self-comparison outcome - the self-calibrating
#          acne counter (footprint = the baseline frame's own red-tile pixels)
#          finds 181 of 342 footprint pixels darkened to black and the
#          single self-pixel flips shadowed (acne IS observable at Depth32Float
#          precision on this scene - the assertion requires oacne > 0 OR the
#          self-pixel flipping, never a weak form); restoring the default bias
#          redraws BYTE-IDENTICAL to frame A (neutrality witness). O2 bias
#          refusals (negative / >0.1 / NaN / inf -> rc 1) with a behavioral
#          no-mutation proof (post-refusal redraw byte-identical). O3 EYE
#          DISTANCE: set_eye_dist(30) invalidates (all-lit witness) and the
#          re-render matches an INDEPENDENT eye-parameterized closed-form oracle
#          (sh_expected_depth_d: depth = (d - dot(P,L) - near)/(far-near)) at
#          the SAME texels - texel positions are eye-distance INDEPENDENT (the
#          s/u basis is orthogonal to L), pinned by shadow-center-texel ==
#          occluder-texel; then the CLIP signature at d=9 (accepted: strictly
#          between near 8 / far 40): a dedicated near-camera quad at z=+2 (view
#          distance ~7.11 < near) clips - center texel reads cleared 1.0 exactly
#          - while the in-range occluder records its d=9 oracle depth (the
#          Z-signature like R101's volume leg; the d=24 baseline first proves
#          the quad records when in-volume); refusals (0 / negative / ==near /
#          ==far / >far / NaN / inf -> rc 1) with an ELEMENT-WISE two-snapshot
#          no-mutation proof of the full 512x512 map; restore to 24. O4 VIZ-LANE
#          bias plumbing: the binary viz self-probe reads 255 under BOTH the
#          default bias and 0.05 (the viz shader reads the BiasU uniform per
#          call - the knob reaches all four shadow-consuming shaders). All four
#          edited WGSL sources (binary main / PCF main / binary viz / viz-PCF)
#          were pre-verified on real Metal via a standalone probe BEFORE wiring
#          (abort-trap discipline): module parse + the new 6/7/3/4-binding
#          layouts + bind groups + draws + setter round-trips + default-restore
#          byte-identity all validate on real Metal.
#          Leg 4 mirrors the knobs through the hd_ wrappers LAST (neutrality by
#          construction): local-gate refusals (negative / >0.1 bias; non-positive
#          eye dist), the C-side joint-validity cross-check (eye dist == near
#          refuses without a local gate), the BIAS NO-invalidation witness (a
#          successful bias set leaves the live map ELEMENT-WISE EQUAL - contrast
#          the light/volume setters' clear), and the EYE invalidation witness
#          (d=30 clears the map to all-lit), then restores both defaults.
#
#   leg 5  ROUND 106 EXTENSION (GPU-FX integration verification via the
#          demo3d opt-in stage): the R96-R105 host-lane features were each
#          verified by ISOLATED legs above but never exercised in a SUSTAINED
#          PER-FRAME RENDER LOOP - the R103 defect (cross-lane buffer reuse
#          aborting when lanes ran out of order) was exactly a sequencing bug
#          isolated legs missed. demo3d gains a DEFAULT-OFF opt-in stage
#          (env var NIUBEE_DEMO3D_FX, non-zero value = ON; unset/"0"/
#          unparseable = OFF) whose 14-frame loop runs per frame: shadow
#          render (light POV, rotation-baked cube + static plane streams) ->
#          PCF-modulated main draws -> depth-fog post-pass (proj range matched
#          to the demo's mat4_perspective 0.1/100), plus one-time knob setters
#          at stage start (set_light MATCHING the per-draw light per the R101
#          caller discipline, set_eye_dist/set_resolution at defaults, set_bias
#          NON-default 0.004, set_pcf on radius 1). This leg REUSES leg 2's
#          binary (the env gate is RUNTIME-only - neutrality proven at the
#          binary level too), runs LAST (R101+ neutrality convention), and:
#          (a) re-runs DEFAULT mode asserting ZERO "demo3d-fx:" lines on
#              stdout/stderr and the 14-frame line (default-off silence);
#          (b) runs FX mode and greps the witness lines: shadow-map texel
#              count > 0 (readback lane inside the loop), PCF-viz intermediate
#              pixel count > 0 (strictly-intermediate grayscale where the
#              binary viz can only write 0/255 - the penumbra probe cluster
#              straddles the predicted x=-1.625 shadow silhouette edge), fog
#              shift > 0 at a cleared-background probe pixel (exact depth
#              readback picks the probe; factor 1 there forces the pure fog
#              color), knobs-ok line, and the UNCHANGED 14-frame count;
#          (c) proves neutrality on disk: the default BMP stays byte-identical
#              across the FX run AND the FX BMP differs from it (the stage is
#              additive, not inert).
#          The sustained-loop verdict is reported by the round's final answer:
#          first green run showed NO new sequencing/interaction defect (the
#          R103/R105 trap families did not reproduce under per-frame
#          repetition of shadow-render -> draws -> viz -> redraw -> fog ->
#          composite -> copy).
# WHY NATIVE-ONLY (documented gaps, do NOT fake these legs):
#   - Windows: the win host lacks the offscreen readback family
#     (nh_init_offscreen/nh_copy_pixels/nh_pixel_bytes), so end-to-end pixel
#     verification is unavailable there (VM checklist fact). The signed-off
#     wrappers exist on win (real implementations rendering into the window
#     target), they just cannot be pixel-verified headlessly.
#   - wasip1: GPU paths cannot be verified under wasm (perf-demo single-leg
#     precedent).
#   - GPU-less CI runners: a Blood test that CALLS a host service would
#     hard-link wgpu-native and dyld-crash the ubuntu `blood test` job at
#     process load - which is why this feature ships NO Blood test file in
#     the workspace suite (packages/niubee.host tests proved to pull the
#     package's c_sources into every test binary) and verification lives here
#     instead, gated on the vendor library being present.
#
# PLACEMENT NOTE: the round-96 plan asked for runtime/host_depth.blood +
# runtime/host_depth_tests.blood. The CI separation lint (.github/workflows/
# ci.yml "engine/demo separation lint") forbids host-layer references under
# runtime/, and a runtime-declared extern service cannot be provided there at
# all (runtime/package.blood declares no .Ffi capability; its deps carry no
# allow_ffi - both verified by probe during the round). The wrapper therefore
# lives in packages/niubee.host/host_depth.blood (hd_ prefix kept), and this
# script carries the verification the task allowed as the alternative.
#
# REQUIREMENTS: blood toolchain on PATH; vendor wgpu-native fetched
# (scripts/fetch-wgpu.sh) for the platform; X11 dev headers on the linux leg.
# Exits non-zero on any mismatch. Teeth record (round 96): mutating the
# Blood leg's center expectation from the near tile to the far tile made the
# check FAIL (exit 1, delta 153 > 6) before reverting - the occlusion assert
# has teeth. Teeth record (round 98, U2 sampleable-depth): (A) inverting the
# C-harness ordering assert (dn < df -> dn > df) made the check FAIL (exit 1
# at leg 3) before reverting; the FIRST mutant run exposed a missing failure
# gate after the new depth section (it printed FAIL but exited 0) - fixed by
# gating g_fails before "checks green", then the mutant failed as required.
# (B) inverting the Blood leg's ordering assert (dn >= df -> df >= dn) made
# the check FAIL (exit 1 at leg 4, near=221 far=241) before reverting - both
# depth-ordering asserts have teeth.
# Teeth record (round 99, U2 depth-readback): four independent mutations,
# each confirmed firing before reverting - (A) leg-3 ordering inverted
# (rn < rf -> rn > rf): FAIL exit 1 at leg 3 ("readback ordering
# near<far<bg"); (B) leg-3 precision witness flipped to EXPECT the quantized
# value (dq > 1e-6 -> dq <= 1e-6): FAIL exit 1 at leg 3 ("f32 readback
# differs from 8-bit quantized value") - a full-precision readback cannot
# satisfy a quantization expectation; (C) leg-4 ordering inverted (rn >= rf
# -> rn <= rf): FAIL exit 1 at leg 4 (near=0.8685352 far=0.944802);
# (D) leg-4 precision witness flipped (dqn <= 1e-6 -> dqn > 1e-6): FAIL
# exit 1 at leg 4 (dqn=0.001868546). Both the ordering and the precision
# witness have teeth on BOTH legs.
# Teeth record (round 100, U2 GPU shadow map): three independent mutations,
# each confirmed firing before reverting - (A) leg-3 shadow ordering inverted
# (r_shc < e_recv -> r_shc > e_recv): FAIL exit 1 at leg 3 ("shadow-center
# depth below receiver depth (occluder closer to light)"); (B) leg-3 oracle
# v-flip (sh_texel's v = 0.5 - ny/2 -> 0.5 + ny/2, mis-calibrating the
# texel mapping): FAIL exit 1 at leg 3 with THREE failures ("occluder shadow
# depth matches oracle", "shadow-center depth below receiver depth", "lit
# receiver shadow depth matches oracle") - the oracle-agreement asserts have
# teeth against a mis-calibrated convention; (C) leg-4 shadow ordering
# inverted (r_shc >= e_recv -> r_shc <= e_recv): FAIL exit 1 at leg 4
# ("shadow ordering broken r_shc=0.5443425 recv_own=0.61048543") - fires on
# CORRECT data, proving the comparison direction is load-bearing.
# Teeth record (round 100 Phase B, U2 shadow viz): two independent mutations,
# each confirmed firing before reverting - (D) leg-3 shadowed-probe
# expectation inverted (v1 == 0 -> v1 == 255): FAIL exit 1 at leg 3
# ("shadowed probe reads factor 0 (grayscale)"); (E) leg-4 lit-probe
# expectation inverted (f_lit != 255 -> f_lit != 0): FAIL exit 1 at leg 4
# ("lit probe not 255 (255)") - fires on CORRECT data, proving the exact
# lit/shadowed byte expectations are load-bearing on both legs.
# Teeth record (round 100 Phase C, U2 main-pipeline integration): two
# independent mutations, each confirmed firing before reverting - (F) leg-3
# J-section shadowed-receiver expectation inverted (js == 0 -> js == 255):
# FAIL exit 1 at leg 3 ("phase C shadowed receiver reads black (factor 0)");
# (G) leg-4 shadowed-pixel condition inverted (ssr != 0 || ... -> ssr == 0 &&
# ...): FAIL exit 1 at leg 4 ("phase C shadowed pixel not black (0,0,0)") -
# fires on CORRECT data, proving the main-pipeline modulation asserts are
# load-bearing on both legs. Phase C regression note: the Blood leg's red
# counter stays BYTE-IDENTICAL to the R96-R99 baseline (1296 - the occluder
# uses counter-neutral slate tile 1); the blue counter drops 2800 -> 2541
# SOLELY through the intended effect (259 far-cube pixels fall into the
# occluder's shadow via the main pipeline's modulation) - every asserted
# pixel COLOR stays byte-identical (all center/ring/self-calibrated asserts
# pass unmodified).
# Teeth record (post-round-100 light unification/configurability): three
# independent mutations, each confirmed firing before reverting - (A) leg-3 K
# new-direction expected texel mis-calibrated (shadow-center probe (-4,0,-6)
# -> (-3,0,-6), a wrong rational offset under L=normalize(1,0,1)): FAIL exit
# 1 at leg 3 ("K shadow-center texel equals occluder texel (same light ray)")
# - fires alone (the other K asserts tolerate the adjacent texel), proving the
# closed-form texel prediction is load-bearing; (B) leg-3 L volume-clipping
# expectation inverted (deep-receiver center texel == 1.0 -> != 1.0): FAIL
# exit 1 at leg 3 ("L default volume clips the deep receiver") - fires on
# CORRECT data, proving the default-volume clip signature is load-bearing;
# (C) leg-3 K invalidation witness inverted (post-set all-lit counter knon ==
# 0 -> != 0): FAIL exit 1 at leg 3 ("K light change cleared the map to
# all-lit (invalidation policy)") - fires on CORRECT data, proving the
# clear-to-all-lit policy assert is load-bearing. Neutrality evidence: every
# pre-existing leg value stays BYTE-IDENTICAL to the pre-change baseline
# (leg-3 red=784 blue=1332, shadow occ=0.558962941, cleared=238047, viz
# 0/255/255, phase-C (0,0,0)/(0,0,255)/255; leg-4 near=221 far=241,
# readback 0.8685352/0.944802, witness 0.001868546, shadow occ=0.5443425,
# viz 0/255/255, counters red=1296 blue=2541).
# Teeth record (round 102, core-mediated depth-consuming post-FX - depth fog):
# three independent mutations, each confirmed firing before reverting - (A) leg-3
# M1 near-pixel expectation inverted (byte-identical mndiff == 0 -> mndiff != 0,
# i.e. EXPECT a fog shift where the factor is provably 0): FAIL exit 1 at leg 3
# ("MUTANT-A near pixel expected fog-shifted") - fires on CORRECT data, proving
# the near-invariance assert is load-bearing; (B) leg-3 M3 monotonicity direction
# inverted (non-decreasing qsh[0] <= qsh[1] <= qsh[2] -> non-increasing >=): FAIL
# exit 1 at leg 3 ("MUTANT-B monotonicity direction inverted") on the measured
# strictly-increasing shifts 48/191/335 - fires on CORRECT data, proving the
# gradient-monotonicity comparison direction is load-bearing; (C) leg-4 fog
# near-pixel expectation inverted (ndiff != 0 -> ndiff == 0, expect a shift where
# factor 0 holds): FAIL exit 1 at leg 4 ("MUTANT-C fog near pixel expected
# fog-shifted (ndiff=0)") - fires on CORRECT data, proving the Blood-leg
# near-invariance assert is load-bearing too. Neutrality evidence: every pre-
# existing leg value stays BYTE-IDENTICAL to the pre-change baseline (leg-3
# red=784 blue=1332, readback 0.901901901/0.968635321, witness 0.000058889,
# shadow occ=0.558962941, cleared=238047, viz 0/255/255, phase-C (0,0,0)/
# (0,0,255)/selfR=255, K/L texels+values unchanged; leg-4 near=221 far=241,
# readback 0.8685352/0.944802, witness 0.001868546, shadow occ=0.5443425, viz
# 0/255/255, counters red=1296 blue=2541) - the new fog legs run LAST so
# neutrality holds by construction. Fog-leg measured values (first green run):
# M1 near d=2.000000 f=0 (byte-identical), far d=6.000009 f=0.750002 pre
# (0,0,255) -> post (0,191,64) (closed-form round(255*0.75)=191 / round(255*
# 0.25)=64, tolerance 1), bg d=100.001526 f=1 pure fog exact; M3 gradient
# f=0.125000/0.500000/0.875002 shift=48/191/335; leg-4 near d=1.5000006 f=0
# shift=0, far d=3.500004 f=0.750002 shift=297.
# Teeth record (round 103, PCF soft shadows): two independent mutations, each
# confirmed firing before reverting - (A) leg-3 N penumbra expectation inverted
# to expect PURE BINARY (penbyte > 0 && penbyte < 255 -> penbyte == 0 ||
# penbyte == 255, i.e. EXPECT the binary result where the kernel provably
# softens): FAIL exit 1 at leg 3 ("MUTANT-A penumbra byte expected PURE
# BINARY") on the measured byte 85 (strictly intermediate) - fires on CORRECT
# data, proving the penumbra-intermediate assert is load-bearing; (B) leg-3 N
# monotonicity direction inverted (strictly decreasing nmb[i] > nmb[i+1] ->
# non-decreasing <=): FAIL exit 1 at leg 3 ("N measured r=2 factors strictly
# decreasing along gradient") on the measured strictly-decreasing sequence
# 255/204/153/102/51 - fires on CORRECT data, proving the gradient-monotonicity
# comparison direction is load-bearing. Neutrality evidence: every pre-existing
# leg value stays BYTE-IDENTICAL to the pre-change baseline (leg-3 red=784
# blue=1332, readback 0.901901901/0.968635321, witness 0.000058889/0.015015,
# shadow occ=0.558962941, cleared=238047, viz 0/255/255, phase-C (0,0,0)/
# (0,0,255)/selfR=255, K/L texels+values unchanged, M fog values unchanged;
# leg-4 near=221 far=241, readback 0.8685352/0.944802, witness 0.001868546,
# shadow occ=0.5443425, viz 0/255/255, counters red=1296 blue=2541) - the new
# PCF legs run LAST so neutrality holds by construction. PCF-leg measured
# values (first green run): leg-3 N gradient r=2 oracle 1.0/0.8/0.6/0.4/0.2 ->
# bytes 255/204/153/102/51 (exact oracle match); deepsh/deeplit bytes 0/255
# exact; pen r=1 x=-0.240 center-binary=0 pcf=3/9 byte 85; r=0 parity byte 0 ==
# binary; r=2 pen oracle 0.4 byte 102; mainpix deepsh bin==pcf==(0,0,0),
# deeplit bin==pcf==(0,0,255), pen bin=(0,0,255) vs pcf=(0,0,170); leg-4 pcf
# pen x=0.23 f=1/3, viz sh/lit/pen = 0/255/85, framediff=105, knob-off restore
# byte-identical.
# Teeth record (round 104, bias + eye-distance state knobs): two independent
# mutations, each confirmed firing before reverting - (A) leg-3 O1b large-bias
# self-pixel expectation inverted (expect SHADOWED where the headroom provably
# keeps it lit: oorB > 150 -> oorB < 150): FAIL exit 1 at leg 3 ("MUTANT-A
# large-bias self-pixel expected shadowed") on the measured self=(255,0) -
# fires on CORRECT data, proving the self-witness robustness assert is
# load-bearing; (B) leg-3 O3b clip expectation inverted (expect the near-camera
# quad's center texel != 1.0 where it provably clips at d=9): FAIL exit 1 at
# leg 3 ("MUTANT-B d9 near-camera texel expected recorded") on the measured
# exactly-1.0 cleared texel - fires on CORRECT data, proving the eye-distance
# clip signature is load-bearing. Neutrality evidence: every pre-existing leg
# value stays BYTE-IDENTICAL to the pre-change baseline (leg-3 red=784
# blue=1332, readback 0.901901901/0.968635321, witness 0.000058889/0.015015,
# shadow occ=0.558962941, cleared=238047, viz 0/255/255, phase-C (0,0,0)/
# (0,0,255)/selfR=255, K/L texels+values unchanged, M fog values unchanged,
# N gradient 255/204/153/102/51 + pen 85 + mainpix values unchanged; leg-4
# near=221 far=241, readback 0.8685352/0.944802, witness 0.001868546, shadow
# occ=0.5443425, viz 0/255/255, counters red=1296 blue=2541, pcf framediff=105)
# - the new O legs run LAST so neutrality holds by construction. O-leg measured
# values (first green run): bias 0.05 framediff=0 self=(255,0) deepsh=(0)
# deeplit=(255); bias 0 acne footprint=342 darkened=181 selfpixel=(0,0)
# (ACNE OBSERVABLE); d30 occ=0.768390298 want=0.768522620 texels 120630/120630
# (shadow-center == occluder texel); d24 near=0.441037238 want=0.441074431;
# d9 near_texel=1.000000000 (exact clip) occ=0.090212911 want=0.090175569;
# viz self-probe 255/255 (default/0.05).
#          ROUND 105 EXTENSION (shadow-map RESOLUTION configurability - the
#          R104 gap-analysis top item): section P runs LAST (R101-R104
#          neutrality convention) and the harness gains a SECOND "pres"
#          invocation. P0 snapshots the live 512 map (J scene, default state);
#          P1 resizes 512 -> 256 (rc 0, readback count 256^2 proving the
#          staging reset + state-driven total, ALL-LIT invalidation witness,
#          re-render + R100-style oracle ordering at 256 texels via the
#          resolution-parameterized sh_texel_r, structural identity
#          shadow-center == occluder texel 30107/30107); P2 THE PENUMBRA
#          SCALING WITNESS (the quality-tuning proof that the PCFP texel field
#          tracks the configured resolution): at 256/512/1024 the r=1 strictly-
#          intermediate world-x band width MEASURED 0.1250/0.0600/0.0250 -
#          STRICTLY DECREASING (~2 * 16/res texels; a baked 1/512 texel field
#          would make all three identical) - and nine GPU-measured probes (three
#          per resolution through nh3d_shadow_viz_pcf_3d) read bytes EXACTLY
#          matching their OWN resolution's oracle (170 = round(255*2/3) /
#          85 = round(255*1/3), all strictly intermediate); P3 MAIN-PIPELINE
#          pickup at 256: binary draw deep extremes exact (shadowed (0,0,0) /
#          lit (0,0,255) through the REBUILT g_3d_bg) and the PCF variant's
#          deep extremes converge identically (rebuilt g_3d_pcfbg); P4 binary
#          viz pickup at 256 (shadowed 0 / self 255 through the rebuilt
#          g_3d_svbg); P5 refusal battery (0 / 127 / 2049 / -1 / INT_MAX -> rc
#          1) with an ELEMENT-WISE two-snapshot no-mutation proof; P6 NPOT
#          sanity 384 (arbitrary-domain claim: rc 0, count 384^2, oracle
#          ordering at 384 texels - occ=0.580976248 want=0.581022680, texels
#          67816/67816); P7 equal-value FULL RESET at 384 (map clears all-lit
#          even when unchanged - predictable-set semantics); P8 restore 512 +
#          re-render BYTE-IDENTICAL to the P0 snapshot (round-trip diff=0 of
#          262144). The "pres" invocation proves the PRE-CREATION route:
#          set_resolution(256) BEFORE any draw/probe records the resolution
#          with no GPU work, and the FIRST creation builds at it (readback
#          count 256^2, oracle ordering at 256 texels 30855/30855, occ=
#          0.558970273 want=0.558925569). Leg 4 mirrors the knob through the
#          hd_ wrapper LAST: local-gate refusals (127 / 2049 / 0 / -5), the
#          wrapper-chain staging-reset + count witness (256^2), the
#          invalidation clear, a working render at the new extent, and the
#          restore-to-512 count witness. ABORT-TRAP PRE-VERIFICATION (house
#          discipline): the resize lifecycle was probed on real Metal via a
#          STANDALONE program BEFORE wiring - texture recreation (512->256->
#          384 NPOT->1024 + churn 256/1024/384/512/128), bind-group rebuild
#          order, release order (bind groups -> view -> destroy+release
#          texture), draw-after-resize comparison sampling through the rebuilt
#          bind group, staging-lane reset, maxTextureDimension2D=8192 vs the
#          2048 cap - ALL GREEN. DEFECT FOUND DURING VERIFICATION (the
#          discipline earning its keep): the FIRST wiring had the rebind
#          helpers read the g_3d_shview GLOBAL before the swap, so every
#          rebuilt bind group captured the OLD view and the next draw aborted
#          with the exact trap-family symptom ("In a draw command ... Texture
#          has been destroyed" at wgpuQueueSubmit); fixed by passing the new
#          view EXPLICITLY into the four rebind helpers (globals swap only
#          after every rebuild succeeds - rollback-safe). The post-resize
#          draw witnesses (P2 measure loop / P3 / P4) are what caught it.
# Teeth record (round 105, shadow-map resolution): two independent mutations,
# each confirmed firing before reverting - (A) leg-3 P2 scaling expectation
# inverted (expect the band widths IDENTICAL across resolutions: w256 > w512
# && w512 > w1024 -> w256 == w512 && w512 == w1024, i.e. EXPECT the baked-
# texel behavior where resolution does not flow into PCFP.texel): FAIL exit 1
# at leg 3 ("MUTANT-A penumbra band widths expected identical") on the
# measured strictly-decreasing 0.1250/0.0600/0.0250 - fires on CORRECT data,
# proving the scaling witness is load-bearing; (B) leg-3 P5 refusal
# expectation inverted (res 127 expected ACCEPTED: == 1 -> == 0): FAIL exit 1
# at leg 3 ("MUTANT-B res 127 expected accepted") - fires on CORRECT data,
# proving the domain-boundary refusal is load-bearing. Neutrality evidence:
# every pre-existing leg value stays BYTE-IDENTICAL to the pre-change baseline
# (leg-3 caps=15, red=784 blue=1332, depth near=230 far=247 bg=255, readback
# 0.901901901/0.968635321, witness 0.000058889/0.015015, shadow occ=
# 0.558962941 cleared=238047, viz 0/255/255, phase-C (0,0,0)/(0,0,255)/
# selfR=255, K/L texels+values unchanged, M fog 48/191/335, N gradient
# 255/204/153/102/51 + pen 85 + mainpix values unchanged, O bias/acne/d30/
# d24/d9/viz values unchanged; leg-4 near=221 far=241, readback
# 0.8685352/0.944802, witness 0.001868546, shadow occ=0.5443425, viz
# 0/255/255, counters red=1296 blue=2541, pcf framediff=105) - the new P/pres
# legs run LAST so neutrality holds by construction. P-leg measured values
# (first green run): P1 occ=0.580645800 want=0.581022680 texels 30107/30107;
# P2 widths 0.1250 [-0.340,-0.215] / 0.0600 [-0.275,-0.215] / 0.0250
# [-0.255,-0.230], measured bytes 170/170/85 (256), 170/170/85 (512),
# 170/85/85 (1024) all exact-oracle; P3 main@256 (0,0,0)/(0,0,255),
# pcf@256 B=0/255; P4 viz@256 0/255; P6 384 occ=0.580976248 texels
# 67816/67816; P8 round-trip diff=0; pres occ=0.558970273 want=0.558925569
# texels 30855/30855.
# Teeth record (round 106, demo3d FX opt-in sustained-loop stage): one
# independent mutation, confirmed firing before reverting - (A) leg-5 fog-shift
# expectation inverted (FSHIFT -le 0 -> -ne 0, i.e. EXPECT a zero shift where
# the cleared-background probe provably shifts by the pure-fog amount): the
# mutant run FAILed (exit 1, "MUTANT-A fired: fog shift expected zero but
# measured 345") on CORRECT data - fires alone, proving the fog-shift witness
# is load-bearing. Neutrality evidence: the default-mode BMP stays BYTE-
# IDENTICAL to the pre-change baseline across every run (md5
# 9fe84cdbeebd3900f6b79a00e0355834 - captured BEFORE the demo3d change and
# re-verified after), default mode prints ZERO demo3d-fx lines (leg 5a), the
# FX BMP differs from the default (leg 5c - additive, not inert), and every
# pre-existing leg value stays byte-identical to the documented baselines
# (leg-3 red=784 blue=1332 ... P-leg values; leg-4 near=221 far=241,
# readback 0.8685352/0.944802, witness 0.001868546, shadow occ=0.5443425,
# viz 0/255/255, counters red=1296 blue=2541, pcf framediff=105 - the new
# leg 5 runs LAST so neutrality holds by construction). FX-leg measured values
# (first green run): shadow texels=52962/262144, pcf viz intermediate pixels=
# 14 (16 probes r=1, cluster straddling the predicted x=-1.625 silhouette
# edge), fog probe (0,0) pre=(3,3,6) post=(89,115,153) shift=345 (post ~= the
# documented fog color round(0.35/0.45/0.6 * 255) = 89/115/153 within UNORM
# rounding), frames=14 unchanged. SUSTAINED-LOOP VERDICT: first green run -
# NO new sequencing/interaction defect surfaced (the R103 cross-lane buffer-
# reuse and R105 stale-handle trap families did NOT reproduce under per-frame
# repetition of shadow-render -> PCF draws -> viz -> redraw -> fog ->
# composite -> copy across 14 frames with interleaved readbacks).
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
REPO=$PWD
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

OS=$(uname -s)
case "$OS" in
  Darwin)
    HOST_SRC="packages/niubee.host/host.m"
    VENDOR_DIR="packages/niubee.host/vendor"
    WGPU_LIB="libwgpu_native.dylib"
    LIBENV_VAR="DYLD_LIBRARY_PATH"
    HOST_LIBS="-lwgpu_native -lm -framework Cocoa -framework QuartzCore -framework Metal -framework IOKit -framework AppKit"
    ;;
  Linux)
    HOST_SRC="packages/niubee.host/host_linux.c"
    VENDOR_DIR="packages/niubee.host/vendor-linux"
    WGPU_LIB="libwgpu_native.so"
    LIBENV_VAR="LD_LIBRARY_PATH"
    HOST_LIBS="-lwgpu_native -ldl -lpthread -lm -lX11"
    ;;
  *)
    echo "SKIP: $OS has no native GPU host leg (see header: win-offscreen readback gap; wasip1 GPU gap)."
    exit 0
    ;;
esac

if [ ! -f "$VENDOR_DIR/lib/$WGPU_LIB" ]; then
  echo "FAIL: $VENDOR_DIR/lib/$WGPU_LIB missing - run scripts/fetch-wgpu.sh first."
  exit 1
fi

echo "== leg 1: workspace parse health =="
blood check

echo "== leg 2: existing FFI chain regression (demo3d) =="
blood build demo.three.main --dev -o "$WORK/demo3d"
# dbg() reports on stderr - merge before grepping.
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/demo3d" 2>&1 | grep -q "rendered 14 frames"
echo "leg 2 ok: demo3d rendered 14 frames"

echo "== leg 3: signed-off C surface end-to-end (harness) =="
cat > "$WORK/hd_check.c" << 'CEOF'
// U2 route B (round 96) signed-off host depth lane - C harness (compiled
// against the host TU + render3d_common.c; test_host.c precedent). Asserts:
//   A. fail-closed probe BEFORE any host init (rc 0),
//   B. signed-off probe live after init + atlas upload (bit0),
//   C. invalid-descriptor refusals (C twin of hd_list_valid in host_depth.blood),
//   D. depth-tested occlusion through nh3d_draw_mesh_list_3d: near red quad
//      FIRST (clear_first=1), far blue quad SECOND - only a working depth
//      buffer keeps the near quad visible at center (THE TEETH: without depth
//      testing the far quad would overwrite it),
//   E. element-wise readback asserts (BGRA layout: byte0=B, byte1=G, byte2=R).
//   F. U2 sampleable-depth sign-off (round 98): cap bit1 live, the
//      nh3d_depth_sample_3d pass readable through composite/copy-pixels, and
//      absolute depth-ordering asserts (near < far at probe pixels).
//   G. U2 depth-readback sign-off (round 99): cap bit2 live, exact f32
//      readback via nh3d_depth_readback_3d - ordering near<far<bg, values
//      matching the scene projection, PRECISION WITNESS vs the 8-bit
//      round-trip (differs from dn/255 AND off the 8-bit grid), all samples
//      within [0,1], background exactly 1.0, refusal/truncation forms.
//   H. U2 GPU shadow map sign-off (round 100): cap bit3 live, the SAME
//      occlusion scene rendered from the documented light POV into the
//      independent 512x512 shadow target via nh3d_shadow_render_3d, and
//      exact f32 light-space depths via nh3d_shadow_readback_3d. The
//      harness carries an INDEPENDENT closed-form oracle of the documented
//      convention (render3d_common.h: L = normalize(0.25,0.25,1) toward the
//      light, eye L*24 -> origin, ortho half 8 / near 8 / far 40); the C
//      core builds the same mapping through a matrix product, so agreement
//      validates both. Asserts: occluder texel matches its expected light
//      depth; the shadow-center texel (-1,-1,-6 on the far plane - the near
//      quad's shadow lands there by EXACT rational displacement design)
//      records the OCCLUDER's depth, strictly below the receiver's own depth
//      there and below the lit-receiver texel (1.5,0,-6); background texel
//      (6,6,-6) reads cleared 1.0 exactly; every sample within [0,1]; a
//      cleared-fraction counter; refusal/truncation forms on both entries.
//   I. U2 GPU shadow map Phase B (round 100): comparison-sampling shadow
//      visualization via nh3d_shadow_viz_3d - three world-space probes
//      (shadow center / lit point / occluder self) rendered as screen-space
//      quads at their main-view positions, each fragment comparing against
//      the shadow map (textureSampleCompare, Less + documented 0.002 bias);
//      exact expected bytes: shadowed probe 0, lit probe 255, occluder
//      self-probe 255 (bias witness), grayscale channels equal, and the
//      shadowed probe STRICTLY darker than the lit one.
//   J. U2 GPU shadow map Phase C (round 100): MAIN-PIPELINE shadow
//      integration on a dedicated off-axis scene (occluder quad (1,0,-3),
//      receiver quad (0,0,-6)): shadow-render first, then the main draw -
//      the fragment stage's textureSampleCompare modulation must make the
//      shadowed receiver pixel read EXACT black (blue tile x factor 0), the
//      lit receiver pixel read the exact blue tile (factor 1), and the
//      occluder's own pixel stay un-shadowed (bias witness); shadowed
//      strictly darker than lit through the MAIN pipeline. All sections
//      above are undisturbed (J draws last; the centered R96-R99 scenes keep
//      their shadows hidden behind the occluder from the camera, so their
//      asserted pixels stay byte-identical under Phase C).
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <math.h>

extern int nh_init_offscreen(int w, int h);
extern int nh_upload_atlas(const uint8_t *px, uint32_t w, uint32_t h);
extern void nh_set_gi(float amb);
extern int nh_composite(void);
extern int nh_copy_pixels(uint8_t *dst, size_t n);
extern uint64_t nh_pixel_bytes(void);
extern int nh3d_depth_probe(void);
extern int nh3d_draw_mesh_list_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                  const uint64_t *vert_off, const uint64_t *vert_n,
                                  const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                  const float *view_proj, const float *light, float ambient, int clear_first);
extern int nh3d_depth_sample_3d(void);
extern int nh3d_depth_readback_3d(float *out, uint64_t max_samples);
extern int nh3d_shadow_render_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                 const uint64_t *vert_off, const uint64_t *vert_n,
                                 const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                 int clear_first);
extern int nh3d_shadow_readback_3d(float *out, uint64_t max_samples);
extern int nh3d_shadow_viz_3d(const float *probes, uint64_t nprobes, const float *view_proj);
extern int nh3d_shadow_set_light_3d(const float *dir);
extern int nh3d_shadow_set_volume_3d(float half_extent, float z_near, float z_far);
extern int nh3d_postfx_depth_fog_3d(float density, float fog_z_near, float fog_z_far,
                                    float proj_z_near, float proj_z_far, const float *fog_rgb);
extern int nh3d_shadow_set_pcf_3d(int enabled, float radius);
extern int nh3d_shadow_viz_pcf_3d(const float *probes, uint64_t nprobes, const float *view_proj, float radius);
extern int nh3d_shadow_set_bias_3d(float bias);
extern int nh3d_shadow_set_eye_dist_3d(float dist);
extern int nh3d_shadow_set_resolution_3d(int res);

#define W 64
#define H 64
static int g_fails = 0;
#define CHECK(cond, msg) do { if (!(cond)) { printf("[hdcheck] FAIL: %s\n", msg); g_fails++; } } while (0)

// Solid-color RGBA8 atlas (8x8 grid of 32px cells): tile 0 red, tile 1 blue,
// rest mid-gray. Tile t occupies u,v in [(t%8)/8,(t%8+1)/8] x [(t/8)/8,(t/8+1)/8],
// matching uv_cell() in runtime/mesh3d.blood.
static void make_atlas(uint8_t *px) {
    memset(px, 0, (size_t)256 * 256 * 4);
    for (int y = 0; y < 256; y++) {
        for (int x = 0; x < 256; x++) {
            int t = (y / 32) * 8 + (x / 32);
            uint8_t r = 128, g = 128, b = 128;
            if (t == 0) { r = 255; g = 0; b = 0; }
            else if (t == 1) { r = 0; g = 0; b = 255; }
            size_t i = ((size_t)y * 256 + (size_t)x) * 4;
            px[i] = r; px[i + 1] = g; px[i + 2] = b; px[i + 3] = 255;
        }
    }
}

// Camera-facing quad: center (0,0,zc), half-size hs, normal +Z (toward the
// camera at origin looking down -Z), CCW winding seen from +Z (front face;
// the pipeline culls Back with frontFace CCW). UVs cover atlas tile fully.
static void add_quad(float *v, uint16_t *idx, int base_v, int base_i,
                     float zc, float hs, int tile) {
    float tu = (float)((tile % 8) / 8.0f);
    float tv = (float)((tile / 8) / 8.0f);
    float du = 1.0f / 8.0f;
    float xs[4] = { -hs, hs, hs, -hs };
    float ys[4] = { -hs, -hs, hs, hs };
    float us[4] = { tu, tu + du, tu + du, tu };
    float vs[4] = { tv, tv, tv + du, tv + du };
    for (int k = 0; k < 4; k++) {
        float *p = v + (base_v + k) * 8;
        p[0] = xs[k]; p[1] = ys[k]; p[2] = zc;
        p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
        p[6] = us[k]; p[7] = vs[k];
    }
    idx[base_i + 0] = (uint16_t)base_v; idx[base_i + 1] = (uint16_t)(base_v + 1); idx[base_i + 2] = (uint16_t)(base_v + 2);
    idx[base_i + 3] = (uint16_t)base_v; idx[base_i + 4] = (uint16_t)(base_v + 2); idx[base_i + 5] = (uint16_t)(base_v + 3);
}

// Round-100 Phase C variant: quad centered at (cx, cy, zc) - the J-section
// occluder sits OFF the camera axis so its shadow lands on a receiver pixel
// that is NOT hidden behind the occluder's own screen footprint. Same
// winding/UV contract as add_quad.
static void add_quad_at(float *v, uint16_t *idx, int base_v, int base_i,
                        float cx, float cy, float zc, float hs, int tile) {
    float tu = (float)((tile % 8) / 8.0f);
    float tv = (float)((tile / 8) / 8.0f);
    float du = 1.0f / 8.0f;
    float xs[4] = { -hs, hs, hs, -hs };
    float ys[4] = { -hs, -hs, hs, hs };
    float us[4] = { tu, tu + du, tu + du, tu };
    float vs[4] = { tv, tv, tv + du, tv + du };
    for (int k = 0; k < 4; k++) {
        float *p = v + (base_v + k) * 8;
        p[0] = cx + xs[k]; p[1] = cy + ys[k]; p[2] = zc;
        p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
        p[6] = us[k]; p[7] = vs[k];
    }
    idx[base_i + 0] = (uint16_t)base_v; idx[base_i + 1] = (uint16_t)(base_v + 1); idx[base_i + 2] = (uint16_t)(base_v + 2);
    idx[base_i + 3] = (uint16_t)base_v; idx[base_i + 4] = (uint16_t)(base_v + 2); idx[base_i + 5] = (uint16_t)(base_v + 3);
}

// Perspective projection mirroring runtime/math3d.blood mat4_perspective
// (column-major GL/WebGPU layout; view = identity for the origin camera).
static void perspective(float *m, float fovy, float aspect, float znear, float zfar) {
    memset(m, 0, 16 * sizeof(float));
    float f = 1.0f / tanf(fovy * 0.5f);
    m[0] = f / aspect;
    m[5] = f;
    m[10] = (zfar + znear) / (znear - zfar);
    m[11] = -1.0f;
    m[14] = (2.0f * zfar * znear) / (znear - zfar);
}

// ---- Round-100 light-convention oracle (section H) --------------------------
// INDEPENDENT closed-form implementation of the documented shadow convention
// (render3d_common.h): directional light L = normalize(0.25, 0.25, 1.0)
// TOWARD the light; eye at L*24 looking at the origin, up +Y; ortho half-
// extent 8, near 8, far 40. The C core builds the same mapping through a
// look_at * ortho matrix product, so oracle-vs-readback agreement validates
// both paths. Expected depth of world point P: d = 24 - dot(P, L),
// depth = (d - 8) / 32 (WebGPU-style ortho, NDC-z [0,1]). Texel: light-space
// x/y via the s/u basis (s = normalize(cross(-L, +Y)), u = cross(s, -L)),
// ndc = view/8, u_tex = ndc_x/2 + 0.5, v_tex = 0.5 - ndc_y/2 (framebuffer
// row 0 / texture v 0 is the TOP row; clip y is up - same convention as the
// R98 depth quad), texel = floor(uv * 512).
#define SH_LX (0.25f / sqrtf(1.125f))
#define SH_LY SH_LX
#define SH_LZ (1.0f / sqrtf(1.125f))

static float sh_expected_depth(float px, float py, float pz) {
    float d = 24.0f - (px * SH_LX + py * SH_LY + pz * SH_LZ);
    return (d - 8.0f) / 32.0f;
}

static int sh_texel(float px, float py, float pz) {
    float ex = SH_LX * 24.0f, ey = SH_LY * 24.0f, ez = SH_LZ * 24.0f;
    float fx = -SH_LX, fy = -SH_LY, fz = -SH_LZ;   // f = normalize(origin - eye) = -L
    // s = normalize(cross(f, up)), up = (0,1,0): cross = (-fz, 0, fx).
    float sx = -fz, sz = fx;
    float sn = sqrtf(sx * sx + sz * sz);
    sx /= sn; sz /= sn;
    // u = cross(s, f) (unit by construction).
    float ux = -sz * fy;
    float uy = sz * fx - sx * fz;
    float uz = sx * fy;
    float dx = px - ex, dy = py - ey, dz = pz - ez;
    float vx = dx * sx + dz * sz;
    float vy = dx * ux + dy * uy + dz * uz;
    float u = (vx / 8.0f) * 0.5f + 0.5f;
    float v = 0.5f - (vy / 8.0f) * 0.5f;
    int tx = (int)floorf(u * 512.0f);
    int ty = (int)floorf(v * 512.0f);
    return ty * 512 + tx;
}

// ---- Post-round-100 configurability oracles (sections K/L) ------------------
// Same closed-form technique as the R100 oracle above, PARAMETERIZED by the
// light direction and the ortho volume (the fixed-direction/fixed-volume
// helpers stay untouched for the pre-existing legs). Expected depth of world
// point P under L/near/far: d = 24 - dot(P, L), depth = (d - near)/(far-near)
// (WebGPU-style ortho, NDC-z [0,1]). Texel: the same s/u light-space basis
// (s = normalize(cross(-L, +Y)), u = cross(s, -L)), ndc = view/half, uv flip
// as above, texel = floor(uv * 512).
static float sh_expected_depth_v(const float *L, float px, float py, float pz,
                                 float znear, float zfar) {
    float d = 24.0f - (px * L[0] + py * L[1] + pz * L[2]);
    return (d - znear) / (zfar - znear);
}

static int sh_texel_v(const float *L, float px, float py, float pz, float half) {
    float ex = L[0] * 24.0f, ey = L[1] * 24.0f, ez = L[2] * 24.0f;
    float fx = -L[0], fy = -L[1], fz = -L[2];   // f = normalize(origin - eye) = -L
    // s = normalize(cross(f, up)), up = (0,1,0): cross = (-fz, 0, fx).
    float sx = -fz, sz = fx;
    float sn = sqrtf(sx * sx + sz * sz);
    sx /= sn; sz /= sn;
    // u = cross(s, f) (unit by construction).
    float ux = -sz * fy;
    float uy = sz * fx - sx * fz;
    float uz = sx * fy;
    float dx = px - ex, dy = py - ey, dz = pz - ez;
    float vx = dx * sx + dz * sz;
    float vy = dx * ux + dy * uy + dz * uz;
    float u = (vx / half) * 0.5f + 0.5f;
    float v = 0.5f - (vy / half) * 0.5f;
    int tx = (int)floorf(u * 512.0f);
    int ty = (int)floorf(v * 512.0f);
    return ty * 512 + tx;
}

// ---- Round-102 fog oracles (section M) ---------------------------------------
// INDEPENDENT closed-form implementation of the documented fog model
// (render3d_common.h): linearize the stored depth (NDC-z [0,1], engine
// projection convention) to view distance, then the LINEAR ramp + premultiplied
// blend. fog_linearize inverts z = -m10 + m14/d (the engine's GL-style
// mat4_perspective storing clip_z/w - the R99 convention): d = 2*zn*zf /
// ((zn+zf) - z*(zf-zn)); anchors z=1 -> d=zf exactly, z=0 -> the harmonic mean
// 2*zn*zf/(zn+zf). fog_expect_byte: the UNORM-stored blend result
// round(fog_c*255*f + scene_byte*(1-f)) - lrintf's round-to-nearest-even
// matches the hardware store (the standalone probe measured delta 0 with this
// exact formula on real Metal).
static float fog_linearize(float z, float zn, float zf) {
    return 2.0f * zn * zf / ((zf + zn) - z * (zf - zn));
}

static float fog_clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

static int fog_expect_byte(float f, float fog_c, int scene_byte) {
    return (int)lrintf(fog_c * 255.0f * f + (float)scene_byte * (1.0f - f));
}

// ---- Round-103 PCF oracles (section N) ---------------------------------------
// INDEPENDENT closed-form implementation of the documented PCF model
// (render3d_common.h): box average of the binary textureSampleCompare results
// over the clamped (2r+1)^2 texel neighborhood centered on the probe's texel.
// sh_uv keeps the FRACTIONAL light-space uv (the texel index alone is not
// enough - the tap offsets are uv-relative); pcf_oracle mirrors the shader's
// comparison exactly (lit iff stored > rz - 0.002 under Less: ref < stored).
// QUANTIZATION NOTE (measured during pre-verification): the occluder's edge
// projects to a VERTICAL line in texel space (the light basis s has no world-Y
// component), so the factor steps by the kernel width per u-texel: r=1 gives
// 4 distinct levels {9,6,3,0}/9, r=2 gives 6 {25,20,15,10,5,0}/25. The
// monotonicity gradient therefore runs at r=2 (5 strictly decreasing points),
// the penumbra/extremes/r=0-parity witnesses at r=1 (the default kernel).
static void sh_uv(float px, float py, float pz, float *u, float *v, float *rz) {
    float ex = SH_LX * 24.0f, ey = SH_LY * 24.0f, ez = SH_LZ * 24.0f;
    float fx = -SH_LX, fy = -SH_LY, fz = -SH_LZ;   // f = normalize(origin - eye) = -L
    // s = normalize(cross(f, up)), up = (0,1,0): cross = (-fz, 0, fx).
    float sx = -fz, sz = fx;
    float sn = sqrtf(sx * sx + sz * sz);
    sx /= sn; sz /= sn;
    // u = cross(s, f) (unit by construction).
    float ux = -sz * fy;
    float uy = sz * fx - sx * fz;
    float uz = sx * fy;
    float dx = px - ex, dy = py - ey, dz = pz - ez;
    float vx = dx * sx + dz * sz;
    float vy = dx * ux + dy * uy + dz * uz;
    *u = (vx / 8.0f) * 0.5f + 0.5f;
    *v = 0.5f - (vy / 8.0f) * 0.5f;
    *rz = sh_expected_depth(px, py, pz);
}

static float pcf_oracle(const float *sdr, float u, float v, float rz, int r) {
    int tx = (int)floorf(u * 512.0f);
    int ty = (int)floorf(v * 512.0f);
    if (tx < 0) tx = 0; if (tx > 511) tx = 511;
    if (ty < 0) ty = 0; if (ty > 511) ty = 511;
    float cref = rz - 0.002f;
    int lit = 0, tot = 0;
    for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
            int sx = tx + dx; if (sx < 0) sx = 0; if (sx > 511) sx = 511;
            int sy = ty + dy; if (sy < 0) sy = 0; if (sy > 511) sy = 511;
            if (sdr[sy * 512 + sx] > cref) lit++;
            tot++;
        }
    }
    return (float)lit / (float)tot;
}

// ---- Round-104 eye-distance oracle (section O) --------------------------------
// The documented convention parameterized by the EYE DISTANCE d (the R100/K/L
// oracles above hardcode 24 and stay untouched for the pre-existing legs). A
// world point P has view distance d - dot(P, L) from the eye at L*d; the ortho
// maps view distances [z_near, z_far] to NDC-z [0, 1], so
//     expected depth = (d - dot(P, L) - z_near) / (z_far - z_near).
// TEXEL POSITIONS ARE EYE-DISTANCE INDEPENDENT: the s/u light-space basis is
// ORTHOGONAL to L, and the eye moves ALONG L, so light-space x/y (and therefore
// uv/texel indices) do not change with d - sh_texel_v stays valid at any d and
// only the DEPTH values move. That is exactly what this section's oracle legs
// pin (same texel, new depth under a moved eye).
static float sh_expected_depth_d(const float *L, float px, float py, float pz,
                                 float d, float znear, float zfar) {
    float vd = d - (px * L[0] + py * L[1] + pz * L[2]);
    return (vd - znear) / (zfar - znear);
}

// ---- Post-round-104 resolution-parameterized oracles (section P) ------------
// The fixed-512 oracles above stay untouched for the pre-existing legs. The
// TEXEL mapping scales with the resolution: texel = floor(uv * res) (uv is
// resolution-INDEPENDENT - the ortho projection maps to [0,1] at any extent -
// so sh_uv's fractional uv feeds these directly). The expected DEPTH is
// resolution-independent (the ortho volume is unchanged). pcf_oracle_r mirrors
// pcf_oracle with the resolution-parameterized texel index + clamp - the
// penumbra-scaling witness's oracle input (at fixed radius the world-space
// intermediate-factor band spans (2r+1)-1 texels... see section P2's comment).
static int sh_texel_r(int res, float px, float py, float pz) {
    float ex = SH_LX * 24.0f, ey = SH_LY * 24.0f, ez = SH_LZ * 24.0f;
    float fx = -SH_LX, fy = -SH_LY, fz = -SH_LZ;   // f = normalize(origin - eye) = -L
    // s = normalize(cross(f, up)), up = (0,1,0): cross = (-fz, 0, fx).
    float sx = -fz, sz = fx;
    float sn = sqrtf(sx * sx + sz * sz);
    sx /= sn; sz /= sn;
    // u = cross(s, f) (unit by construction).
    float ux = -sz * fy;
    float uy = sz * fx - sx * fz;
    float uz = sx * fy;
    float dx = px - ex, dy = py - ey, dz = pz - ez;
    float vx = dx * sx + dz * sz;
    float vy = dx * ux + dy * uy + dz * uz;
    float u = (vx / 8.0f) * 0.5f + 0.5f;
    float v = 0.5f - (vy / 8.0f) * 0.5f;
    int tx = (int)floorf(u * (float)res);
    int ty = (int)floorf(v * (float)res);
    return ty * res + tx;
}

static float pcf_oracle_r(const float *sdr, int res, float u, float v, float rz, int r) {
    int tx = (int)floorf(u * (float)res);
    int ty = (int)floorf(v * (float)res);
    if (tx < 0) tx = 0; if (tx > res - 1) tx = res - 1;
    if (ty < 0) ty = 0; if (ty > res - 1) ty = res - 1;
    float cref = rz - 0.002f;
    int lit = 0, tot = 0;
    for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
            int sx = tx + dx; if (sx < 0) sx = 0; if (sx > res - 1) sx = res - 1;
            int sy = ty + dy; if (sy < 0) sy = 0; if (sy > res - 1) sy = res - 1;
            if (sdr[sy * res + sx] > cref) lit++;
            tot++;
        }
    }
    return (float)lit / (float)tot;
}

// Post-round-104: scan the J scene's shadow-boundary row (y=-0.75, z=-6, the
// N-section gradient line) for the world-x interval where the r=1 PCF factor
// is STRICTLY INTERMEDIATE - the penumbra band. Returns the band width
// (xmax - xmin); *xlo/*xhi receive the bounds; returns 0 when no strictly-
// intermediate probe was found. BAND GEOMETRY (the scaling witness): the
// occluder's edge projects to a VERTICAL texel-space line (the light basis s
// has no world-Y component), so at r=1 exactly TWO center-texel positions have
// a 3-tap window straddling the boundary (factors 2/3 and 1/3) - the band
// spans 2 texels = 2 * (16/res) world units (the ortho maps 16 world units to
// uv [0,1]). At FIXED radius the world-space band width therefore scales as
// 1/resolution: 0.125 at 256, 0.0625 at 512, 0.03125 at 1024 - the measurable
// quality-tuning witness that the PCFP texel field tracks the configured
// resolution (a baked 1/512 would make all three widths identical).
static float pcf_band_scan(const float *sdr, int res, float *xlo, float *xhi) {
    *xlo = 0.0f; *xhi = 0.0f;
    float lo = 1e9f, hi = -1e9f;
    int found = 0;
    for (float x = -0.60f; x <= 0.45f; x += 0.005f) {
        float u, v, rz;
        sh_uv(x, -0.75f, -6.0f, &u, &v, &rz);
        float f1 = pcf_oracle_r(sdr, res, u, v, rz, 1);
        if (f1 > 0.0f && f1 < 1.0f) {
            if (x < lo) lo = x;
            if (x > hi) hi = x;
            found = 1;
        }
    }
    if (!found) return 0.0f;
    *xlo = lo; *xhi = hi;
    return hi - lo;
}

// Screen pixel for a world point under the main vp (the SAME math the C core's
// viz entries use for quad placement). Returns 0 on skip (outside viewport).
static int screen_pixel(const float *vp, float px, float py, float pz, int *ox, int *oy) {
    float sc[4];
    sc[0] = vp[0] * px + vp[4] * py + vp[8] * pz + vp[12];
    sc[1] = vp[1] * px + vp[5] * py + vp[9] * pz + vp[13];
    sc[2] = vp[2] * px + vp[6] * py + vp[10] * pz + vp[14];
    sc[3] = vp[3] * px + vp[7] * py + vp[11] * pz + vp[15];
    if (sc[3] <= 0.0f) return 0;
    float nx = sc[0] / sc[3];
    float ny = sc[1] / sc[3];
    if (nx < -1.0f || nx > 1.0f || ny < -1.0f || ny > 1.0f) return 0;
    float pxf = (nx * 0.5f + 0.5f) * (float)W;
    float pyf = (0.5f - ny * 0.5f) * (float)H;
    if (pxf < 0.0f || pxf >= (float)W || pyf < 0.0f || pyf >= (float)H) return 0;
    *ox = (int)pxf;
    *oy = (int)pyf;
    return 1;
}

int main(int argc, char **argv) {
    // PRE-CREATION mode (post-round-104 resolution knob): verifies the
    // init-time configuration route - nh3d_shadow_set_resolution_3d BEFORE
    // any draw/probe records the resolution with NO GPU work (the shadow core
    // is not ensured yet), and the FIRST creation builds the texture at the
    // recorded extent (readback count res^2, NOT the 512 default). The script
    // runs this mode as a second harness invocation after the full run.
    if (argc > 1 && strcmp(argv[1], "pres") == 0) {
        printf("[hdcheck-pres] pre-creation resolution path\n");
        if (!nh_init_offscreen(W, H)) { printf("[hdcheck-pres] FAIL: nh_init_offscreen\n"); return 1; }
        uint8_t patlas[256 * 256 * 4];
        make_atlas(patlas);
        if (nh_upload_atlas(patlas, 256, 256) <= 0) { printf("[hdcheck-pres] FAIL: atlas\n"); return 1; }
        // Out-of-domain refusals work pre-creation too (fail closed BEFORE any
        // state mutation; the domain check is state-independent).
        CHECK(nh3d_shadow_set_resolution_3d(64) == 1, "pres: res 64 refused pre-creation");
        CHECK(nh3d_shadow_set_resolution_3d(0) == 1, "pres: res 0 refused pre-creation");
        // Pre-creation set: record-only (no GPU work - the core is unensured).
        CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "pres: set 256 pre-creation rc");
        // First creation happens AT the recorded resolution: caps probe bit3 +
        // the readback count proves the created extent (256^2, not 512^2).
        int pcaps = nh3d_depth_probe();
        CHECK((pcaps & 8) != 0, "pres: shadow bit live after first ensure");
        // Minimal two-quad scene (occluder (0,0,-2) hs 0.5, receiver (0,0,-6)
        // hs 2.5): the default light casts the occluder's shadow centered at
        // (-1,-1,-6) by the exact rational displacement design (dz=-4 times
        // (L.x/L.z, L.y/L.z) = (0.25,0.25)), so the shadow-center probe shares
        // the occluder's light ray (structural identity at ANY resolution).
        float pv[2 * 4 * 8];
        uint16_t pi[2 * 6];
        add_quad(pv, pi, 0, 0, -2.0f, 0.5f, 0);
        add_quad(pv + 32, pi + 6, 0, 0, -6.0f, 2.5f, 1);
        const uint64_t pvo[2] = { 0, 4 }, pvn[2] = { 4, 4 };
        const uint64_t pio[2] = { 0, 6 }, pin[2] = { 6, 6 };
        CHECK(nh3d_shadow_render_3d(pv, 16, pi, 12, pvo, pvn, pio, pin, 2, 1) == 0, "pres: shadow render rc");
        static float pdr256[256 * 256];
        int pn = nh3d_shadow_readback_3d(pdr256, (uint64_t)(256 * 256));
        CHECK(pn == 256 * 256, "pres: readback count 256^2 (created at configured res)");
        int pt_occ = sh_texel_r(256, 0.0f, 0.0f, -2.0f);
        int pt_shc = sh_texel_r(256, -1.0f, -1.0f, -6.0f);
        float pe_occ = sh_expected_depth(0.0f, 0.0f, -2.0f);
        float pe_recv = sh_expected_depth(-1.0f, -1.0f, -6.0f);
        printf("[hdcheck-pres] occ=%.9f want=%.9f recv_own=%.9f (texels %d/%d)\n",
               (double)pdr256[pt_occ], (double)pe_occ, (double)pe_recv, pt_occ, pt_shc);
        CHECK(fabsf(pdr256[pt_occ] - pe_occ) <= 0.002f, "pres: occluder depth matches oracle at 256");
        CHECK(pt_shc == pt_occ, "pres: shadow-center texel equals occluder texel at 256");
        CHECK(pdr256[pt_shc] < pe_recv, "pres: shadow-center depth below receiver depth at 256");
        if (g_fails != 0) { printf("[hdcheck-pres] %d failure(s)\n", g_fails); return 1; }
        printf("[hdcheck-pres] checks green\n");
        return 0;
    }
    // A. fail-closed probe BEFORE any host init.
    CHECK(nh3d_depth_probe() == 0, "probe must be 0 before init");

    if (!nh_init_offscreen(W, H)) { printf("[hdcheck] FAIL: nh_init_offscreen\n"); return 1; }

    uint8_t atlas[256 * 256 * 4];
    make_atlas(atlas);
    CHECK(nh_upload_atlas(atlas, 256, 256) > 0, "atlas upload");
    nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)

    // B. signed-off probe live after init + atlas upload (the probe mirrors
    // nh_draw_mesh's preconditions: the depth-tested pipeline binds the atlas).
    int caps = nh3d_depth_probe();
    CHECK((caps & 1) != 0, "depth-stencil bit must be set after init+atlas");
    printf("[hdcheck] caps=%d\n", caps);

    // Scene streams: near red quad (tile 0) + far blue quad (tile 1).
    // INDEX CONTRACT: each mesh's indices are 0-based relative to its own
    // sub-range (the C core copies sub-ranges to buffer offset 0), so both
    // quads are built with base_v=0/base_i=0 at their stream positions and
    // described by exact counts (4 verts / 6 idx each).
    static float verts[2 * 4 * 8];
    static uint16_t idx[2 * 6];
    add_quad(verts, idx, 0, 0, -2.0f, 0.5f, 0);  // mesh 0: near, red
    add_quad(verts + 32, idx + 6, 0, 0, -6.0f, 2.5f, 1); // mesh 1: far, blue (verts 4..7, relative idx)
    const uint64_t voff[2] = { 0, 4 }, vn[2] = { 4, 4 };
    const uint64_t ioff[2] = { 0, 6 }, inn[2] = { 6, 6 };
    float vp[16];
    perspective(vp, 1.0471976f, 1.0f, 0.1f, 100.0f);
    float light[3] = { 0.5f, 0.8f, 0.3f };
    float ln = sqrtf(0.25f + 0.64f + 0.09f);
    light[0] /= ln; light[1] /= ln; light[2] /= ln;

    // C. invalid-descriptor refusals (fail closed; frame untouched).
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 0, vp, light, 1.0f, 1) == 1, "nmesh=0 refused");
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 9, vp, light, 1.0f, 1) == 1, "nmesh=9 refused");
    const uint64_t vbo[2] = { 0, 12 }, vbn[2] = { 8, 8 }; // 12+8 > 16 -> overflow refused
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, vbo, vbn, ioff, inn, 2, vp, light, 1.0f, 1) == 1, "vert overflow refused");
    CHECK(nh3d_draw_mesh_list_3d(NULL, 16, idx, 12, voff, vn, ioff, inn, 2, vp, light, 1.0f, 1) == 1, "null verts refused");

    // D. the signed-off batched draw: near FIRST (clear), far SECOND.
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 2, vp, light, 1.0f, 1) == 0, "batched draw rc");
    CHECK(nh_composite() == 0, "composite rc");

    // E. readback + element-wise occlusion asserts (BGRA: byte0=B, byte1=G, byte2=R).
    uint64_t n = nh_pixel_bytes();
    CHECK(n == (uint64_t)(W * H * 4), "pixel bytes");
    static uint8_t px[W * H * 4];
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "copy pixels");
    if (g_fails != 0) { printf("[hdcheck] %d failure(s) before asserts\n", g_fails); return 1; }
    // BGRA pixel access: channel c (0=B, 1=G, 2=R, 3=A) of pixel (x, y).
    #define PXC(x, y, c) (px[((size_t)(y) * W + (size_t)(x)) * 4 + (size_t)(c)])
    // Center: the near quad must survive the depth test (red dominant).
    CHECK(PXC(32, 32, 2) > 150 && (int)PXC(32, 32, 2) - (int)PXC(32, 32, 0) > 100, "center pixel red (near occludes far via depth)");
    // Ring band (outside the near silhouette, inside the far quad): blue.
    CHECK((int)PXC(50, 32, 0) - (int)PXC(50, 32, 2) > 100 && PXC(50, 32, 0) > 150, "ring pixel (50,32) blue");
    CHECK((int)PXC(14, 32, 0) - (int)PXC(14, 32, 2) > 100 && PXC(14, 32, 0) > 150, "ring pixel (14,32) blue");
    CHECK((int)PXC(32, 50, 0) - (int)PXC(32, 50, 2) > 100 && PXC(32, 50, 0) > 150, "ring pixel (32,50) blue");
    CHECK((int)PXC(32, 14, 0) - (int)PXC(32, 14, 2) > 100 && PXC(32, 14, 0) > 150, "ring pixel (32,14) blue");
    // Whole-frame counters (element-wise scan, never a folded hash): both
    // quads' contributions present; a depth-broken frame would erase red.
    int red_n = 0, blue_n = 0;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            uint8_t rr = PXC(x, y, 2), bb = PXC(x, y, 0);
            if (rr > 150 && rr > bb && (int)rr - (int)bb > 100) red_n++;
            if (bb > 150 && bb > rr && (int)bb - (int)rr > 100) blue_n++;
        }
    }
    CHECK(red_n > 100 && blue_n > 100, "occlusion pattern counters");
    printf("[hdcheck] red=%d blue=%d\n", red_n, blue_n);
    if (g_fails != 0) { printf("[hdcheck] %d failure(s) before depth section\n", g_fails); return 1; }
    // F. U2 sampleable-depth sign-off (round 98): cap bit1 must report the
    // depth texture sampleable, and the depth-sampling pass must make the
    // depth content readable through the existing composite/copy-pixels path
    // (gi=1 passthrough set above; light target black from the clear_first
    // draw). Depth-ordering teeth: the near quad's center-pixel depth must be
    // STRICTLY SMALLER than the far quad's ring-pixel depth (nearer occludes
    // farther => smaller depth) - absolute, no calibration window. The cleared
    // background must read exactly 1.0 (byte 255).
    CHECK((nh3d_depth_probe() & 2) != 0, "sampleable bit set (round 98)");
    CHECK(nh3d_depth_sample_3d() == 0, "depth-sample pass rc");
    CHECK(nh_composite() == 0, "composite rc (depth viz)");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "copy pixels (depth viz)");
    uint8_t dn = PXC(32, 32, 2);   // near quad center (red tile region)
    uint8_t df = PXC(50, 32, 2);   // far quad ring (blue tile region)
    uint8_t db = PXC(2, 2, 2);     // background: cleared depth = 1.0
    printf("[hdcheck] depth near=%u far=%u bg=%u\n", (unsigned)dn, (unsigned)df, (unsigned)db);
    CHECK(dn < df, "near depth strictly smaller than far depth");
    CHECK(dn > 0 && dn < 255, "near depth inside (0,1)");
    CHECK(df > 0 && df < 255, "far depth inside (0,1)");
    CHECK(db == 255, "background depth reads cleared 1.0");
    // G. U2 depth-readback sign-off (round 99): cap bit2 must report the
    // CopySrc readback lane live, and nh3d_depth_readback_3d must hand back
    // EXACT f32 depths. Re-render the occlusion scene first for determinism
    // (the sample pass left the depth texture untouched, but a fresh
    // clear+draw makes the geometry below unambiguous). Count-form rc:
    // positive = samples written, 0 = closed (documented in render3d_common.h).
    CHECK((nh3d_depth_probe() & 4) != 0, "readback bit set (round 99)");
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 2, vp, light, 1.0f, 1) == 0, "re-draw rc");
    static float dr[W * H];
    int nr = nh3d_depth_readback_3d(dr, (uint64_t)(W * H));
    CHECK(nr == W * H, "readback sample count");
    // Refusal forms (fail closed: 0 = closed, never partial garbage).
    CHECK(nh3d_depth_readback_3d(dr, 0) == 0, "max_samples=0 refused");
    CHECK(nh3d_depth_readback_3d(NULL, (uint64_t)(W * H)) == 0, "null out refused");
    CHECK(nh3d_depth_readback_3d(dr, 16) == 16, "truncated readback count");
    // Expected NDC-z from the scene projection (mirrors the shader's f32
    // math; view = identity, quad at constant view z): clip_z = m10*(-zc)
    // + m14, w = zc, NDC-z = clip_z / w (WebGPU z range [0,1]).
    float m10 = (100.0f + 0.1f) / (0.1f - 100.0f);
    float m14 = (2.0f * 100.0f * 0.1f) / (0.1f - 100.0f);
    float en = (m10 * -2.0f + m14) / 2.0f;   // near quad, z=-2 (~0.9019019)
    float ef = (m10 * -6.0f + m14) / 6.0f;   // far quad, z=-6  (~0.9686353)
    float rn = dr[32 * 64 + 32];             // near probe (quad center)
    float rf = dr[32 * 64 + 50];             // far probe (ring pixel)
    float rb = dr[2 * 64 + 2];               // background probe (cleared)
    printf("[hdcheck] readback near=%.9f want=%.9f far=%.9f want=%.9f bg=%.9f (8bit near=%u)\n",
           (double)rn, (double)en, (double)rf, (double)ef, (double)rb, (unsigned)dn);
    CHECK(fabsf(rn - en) <= 0.0002f, "near readback matches projection");
    CHECK(fabsf(rf - ef) <= 0.0002f, "far readback matches projection");
    // (a) ORDERING still holds through the exact path: near < far < bg.
    CHECK(rn < rf && rf < rb, "readback ordering near<far<bg");
    // (b) FULL-PRECISION WITNESS: the f32 readback differs from the 8-bit
    // BGRA round-trip at the near probe (dn = round(depth*255) from the
    // grayscale path above), and rn*255 sits OFF the 8-bit grid - neither
    // is possible for a quantized value.
    float qn = (float)dn / 255.0f;
    float dq = fabsf(rn - qn);
    // Distance to the NEAREST 1/255 grid point, in quantization-step units:
    // any 8-bit-quantized value sits exactly ON the grid (distance 0); the
    // calibrated scene's true depth (~229.985 steps) sits ~0.015 steps off.
    // Threshold 0.001 keeps a wide margin below the scene's value while
    // staying orders above the exact-zero a quantized value would give.
    float frac = fabsf(rn * 255.0f - rintf(rn * 255.0f));
    printf("[hdcheck] witness |f32-8bit|=%.9f grid-dist=%.6f\n", (double)dq, (double)frac);
    CHECK(dq > 0.000001f, "f32 readback differs from 8-bit quantized value");
    CHECK(frac > 0.001f, "readback off the 8-bit quantization grid");
    // (c) BOUNDS: every sample within [0,1]; the background probe reads the
    // cleared depth exactly 1.0.
    int oob = 0;
    for (int k = 0; k < W * H; k++) { if (dr[k] < 0.0f || dr[k] > 1.0f) oob++; }
    CHECK(oob == 0, "all readback depths within [0,1]");
    CHECK(rb == 1.0f, "background readback exactly 1.0");
    // H. U2 GPU shadow map sign-off (round 100): cap bit3 must report the
    // light-POV target live; nh3d_shadow_render_3d draws the SAME occlusion
    // scene from the documented light POV into the independent 512x512 shadow
    // target; nh3d_shadow_readback_3d hands back exact f32 light-space depths.
    // CALIBRATION (convention + oracle documented above): near quad (occluder)
    // center (0,0,-2); its shadow lands on the far plane at (-1,-1,-6) -
    // displacement dz*(L.x/L.z, L.y/L.z) = -4*(0.25,0.25) = (-1,-1), EXACT by
    // design; lit receiver point (1.5,0,-6) (outside the occluder's light-
    // space silhouette, inside the far quad); background probe (6,6,-6)
    // (inside the ortho volume, outside both silhouettes). Tolerance 0.002:
    // half-texel sampling bound ~0.0003 for this scene's depth gradient plus
    // float noise, with margin (the R99 leg's 0.0002 applied to camera-facing
    // quads at constant view-z - not available under a tilted light POV).
    CHECK((nh3d_depth_probe() & 8) != 0, "shadow-map bit set (round 100)");
    CHECK(nh3d_shadow_render_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 2, 1) == 0, "shadow render rc");
    // Refusal forms on the shadow render (fail closed; same contract as the
    // main batched draw).
    CHECK(nh3d_shadow_render_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 0, 1) == 1, "shadow nmesh=0 refused");
    CHECK(nh3d_shadow_render_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 9, 1) == 1, "shadow nmesh=9 refused");
    const uint64_t vbo2[2] = { 0, 12 }, vbn2[2] = { 8, 8 };
    CHECK(nh3d_shadow_render_3d(verts, 16, idx, 12, vbo2, vbn2, ioff, inn, 2, 1) == 1, "shadow vert overflow refused");
    CHECK(nh3d_shadow_render_3d(NULL, 16, idx, 12, voff, vn, ioff, inn, 2, 1) == 1, "shadow null verts refused");
    static float sdr[512 * 512];
    int snr = nh3d_shadow_readback_3d(sdr, (uint64_t)(512 * 512));
    CHECK(snr == 512 * 512, "shadow readback sample count");
    // Refusal forms (fail closed: 0 = closed, never partial garbage).
    CHECK(nh3d_shadow_readback_3d(sdr, 0) == 0, "shadow max_samples=0 refused");
    CHECK(nh3d_shadow_readback_3d(NULL, (uint64_t)(512 * 512)) == 0, "shadow null out refused");
    CHECK(nh3d_shadow_readback_3d(sdr, 16) == 16, "shadow truncated readback count");
    int t_occ = sh_texel(0.0f, 0.0f, -2.0f);      // occluder texel
    int t_shc = sh_texel(-1.0f, -1.0f, -6.0f);    // shadow-center texel (far plane)
    int t_lit = sh_texel(1.5f, 0.0f, -6.0f);      // lit receiver texel
    int t_bg = sh_texel(6.0f, 6.0f, -6.0f);       // cleared background texel
    float e_occ = sh_expected_depth(0.0f, 0.0f, -2.0f);     // ~0.558926
    float e_recv = sh_expected_depth(-1.0f, -1.0f, -6.0f);  // ~0.691508 (receiver's OWN depth at the shadow center)
    float e_lit = sh_expected_depth(1.5f, 0.0f, -6.0f);     // ~0.665728
    float r_occ = sdr[t_occ], r_shc = sdr[t_shc], r_lit = sdr[t_lit], r_bg = sdr[t_bg];
    printf("[hdcheck] shadow occ=%.9f want=%.9f recv=%.9f want=%.9f lit=%.9f want=%.9f bg=%.9f (texels %d/%d/%d/%d)\n",
           (double)r_occ, (double)e_occ, (double)r_shc, (double)e_recv, (double)r_lit, (double)e_lit,
           (double)r_bg, t_occ, t_shc, t_lit, t_bg);
    // Structural identity: the shadow-center probe lies on the SAME light ray
    // as the occluder center, so both must land on the SAME texel.
    CHECK(t_shc == t_occ, "shadow-center texel equals occluder texel (same light ray)");
    // Occluder texel matches its expected light depth (the occluder IS the
    // nearest surface there - it wins the Less depth test against the far
    // quad behind it along the same ray).
    CHECK(fabsf(r_occ - e_occ) <= 0.002f, "occluder shadow depth matches oracle");
    // THE SHADOW ASSERT: at the shadow-center texel the map records the
    // OCCLUDER's depth - strictly below the receiver's own depth there (the
    // occluder is CLOSER TO THE LIGHT than the receiver surface where it
    // casts its shadow) and strictly inside (0,1).
    CHECK(r_shc < e_recv, "shadow-center depth below receiver depth (occluder closer to light)");
    CHECK(r_shc > 0.0f && r_shc < 1.0f, "shadow-center depth inside (0,1)");
    // Lit receiver texel matches its expected depth, and the ordering holds
    // across texels: occluder depth < lit-receiver depth.
    CHECK(fabsf(r_lit - e_lit) <= 0.002f, "lit receiver shadow depth matches oracle");
    CHECK(r_occ < r_lit, "occluder depth strictly below lit receiver depth");
    // Cleared background reads exactly 1.0.
    CHECK(r_bg == 1.0f, "shadow background exactly 1.0");
    // BOUNDS + cleared-fraction counter (element-wise scan, never a folded
    // hash). Threshold 200000/262144 (~76%): the two quads' light-space
    // footprints cover ~10% of the map (measured on first green run: see
    // teeth record), so the cleared majority is large with wide margin.
    int soob = 0, sbg = 0;
    for (int k = 0; k < 512 * 512; k++) {
        if (sdr[k] < 0.0f || sdr[k] > 1.0f) soob++;
        if (sdr[k] == 1.0f) sbg++;
    }
    CHECK(soob == 0, "all shadow depths within [0,1]");
    CHECK(sbg > 200000, "shadow cleared-fraction counter");
    printf("[hdcheck] shadow cleared=%d/262144\n", sbg);
    // I. U2 GPU shadow map Phase B (round 100): comparison-sampling shadow
    // visualization. nh3d_shadow_viz_3d renders one screen-space quad per
    // WORLD-space probe at the probe's main-view screen position; each
    // fragment samples the shadow texture via textureSampleCompare (Less +
    // documented light-ward bias 0.002 NDC-z) and writes the factor as
    // grayscale. Probes (world) + expected pixels (calibrated from the scene
    // projection: pixel = floor((ndc*0.5+0.5)*64) / floor((0.5-ndc.y*0.5)*64)):
    //   V1 (-1,-1,-6)  shadow center on the far quad -> pixel (22,41), factor
    //                   0.0 (occluder recorded: ref 0.6895 > stored 0.5589).
    //   V2 ( 1.5,0,-6) lit point on the far quad     -> pixel (45,32), factor
    //                   1.0 (bias keeps the surface's own depth LIT: ref
    //                   0.6637 < stored ~0.6657).
    //   V3 ( 0,0,-2)   OCCLUDER's own front-face center -> pixel (32,32),
    //                   factor 1.0 - THE BIAS WITNESS (without the bias this
    //                   self-comparison would read 0 or flip with sub-texel
    //                   rounding; with it, ref 0.5569 < stored 0.5589 always).
    // gi=1 + black light target already established (section D's clear_first
    // draw), so composite is a pure passthrough; bytes are EXACT (binary
    // factor: 255 lit / 0 shadowed, no quantization ambiguity).
    float vprobes[9] = { -1.0f, -1.0f, -6.0f,   1.5f, 0.0f, -6.0f,   0.0f, 0.0f, -2.0f };
    CHECK(nh3d_shadow_viz_3d(vprobes, 3, vp) == 0, "shadow viz rc");
    CHECK(nh_composite() == 0, "composite rc (shadow viz)");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "copy pixels (shadow viz)");
    uint8_t v1 = PXC(22, 41, 2);   // shadowed probe (R channel)
    uint8_t v2 = PXC(45, 32, 2);   // lit probe
    uint8_t v3 = PXC(32, 32, 2);   // occluder self-probe (bias witness)
    uint8_t v1g = PXC(22, 41, 1), v2g = PXC(45, 32, 1), v3g = PXC(32, 32, 1);
    uint8_t v1b = PXC(22, 41, 0), v2b = PXC(45, 32, 0), v3b = PXC(32, 32, 0);
    printf("[hdcheck] shadowviz shadowed=%u lit=%u self=%u\n", (unsigned)v1, (unsigned)v2, (unsigned)v3);
    CHECK(v1 == 0 && v1g == 0 && v1b == 0, "shadowed probe reads factor 0 (grayscale)");
    CHECK(v2 == 255 && v2g == 255 && v2b == 255, "lit probe reads factor 255 (grayscale)");
    CHECK(v3 == 255 && v3g == 255 && v3b == 255, "occluder self-probe reads 255 (bias witness)");
    // STRICT DARKNESS: the shadowed probe is strictly darker than the lit one.
    CHECK((int)v1 < (int)v2, "shadowed probe strictly darker than lit probe");
    // J. U2 GPU shadow map Phase C (round 100): MAIN-PIPELINE shadow
    // integration. A dedicated off-axis scene (its own streams, drawn AFTER
    // every other section so nothing above is disturbed): occluder quad at
    // (1.0, 0, -3) half-size 0.5 (red tile 0), receiver quad at (0,0,-6)
    // half-size 2.5 (blue tile 1). The convention light casts the occluder's
    // shadow onto the receiver centered at (0.25, -0.75) (displacement
    // dz*(L.x/L.z, L.y/L.z) = -3*(0.25,0.25) = (-0.75,-0.75) from the
    // occluder center - EXACT by design), and the occluder's screen footprint
    // (px 39..62) leaves the shadow strip's pixel (34,38) VISIBLE (the
    // centered R96-R99 scenes hide their shadows behind the occluder from the
    // camera - this section exists precisely to exercise the modulation).
    // Flow: shadow-render the J scene FIRST (so the main draw samples a fresh
    // map), then the main draw (ambient 1.0 passthrough), composite, readback.
    // Expected bytes are EXACT (binary factor, ambient=1 albedo passthrough):
    //   shadowed receiver pixel (34,38): blue tile x 0 = (0,0,0)
    //   lit receiver pixel (50,18):      blue tile x 1 = (0,0,255)
    //   occluder self pixel (50,32):     red tile, NOT self-shadowed (bias
    //                                    witness): R > 150, R-B > 100
    static float jverts[2 * 4 * 8];
    static uint16_t jidx[2 * 6];
    add_quad_at(jverts, jidx, 0, 0, 1.0f, 0.0f, -3.0f, 0.5f, 0);       // mesh 0: occluder, red
    add_quad_at(jverts + 32, jidx + 6, 0, 0, 0.0f, 0.0f, -6.0f, 2.5f, 1); // mesh 1: receiver, blue
    const uint64_t jvoff[2] = { 0, 4 }, jvn[2] = { 4, 4 };
    const uint64_t jioff[2] = { 0, 6 }, jin[2] = { 6, 6 };
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "J shadow render rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "J main draw rc");
    CHECK(nh_composite() == 0, "composite rc (phase C)");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "copy pixels (phase C)");
    uint8_t js = PXC(34, 38, 0);   // shadowed receiver: B channel (blue tile)
    uint8_t jsl_g = PXC(34, 38, 1), jsl_r = PXC(34, 38, 2);
    uint8_t jl = PXC(50, 18, 0);   // lit receiver: B channel
    uint8_t jll_g = PXC(50, 18, 1), jll_r = PXC(50, 18, 2);
    uint8_t jo_r = PXC(50, 32, 2), jo_b = PXC(50, 32, 0);   // occluder self
    printf("[hdcheck] phaseC shadowed=(%u,%u,%u) lit=(%u,%u,%u) selfR=%u selfB=%u\n",
           (unsigned)jsl_r, (unsigned)jsl_g, (unsigned)js,
           (unsigned)jll_r, (unsigned)jll_g, (unsigned)jl,
           (unsigned)jo_r, (unsigned)jo_b);
    CHECK(js == 0 && jsl_g == 0 && jsl_r == 0, "phase C shadowed receiver reads black (factor 0)");
    CHECK(jl == 255 && jll_g == 0 && jll_r == 0, "phase C lit receiver reads blue tile (factor 1)");
    CHECK(jo_r > 150 && (int)jo_r - (int)jo_b > 100, "phase C occluder self-pixel not shadowed (bias witness)");
    CHECK((int)js < (int)jl, "phase C shadowed strictly darker than lit (main pipeline)");
    // K. Post-round-100 light unification: CONFIGURABLE shadow light. The
    // map currently holds the J scene under the DEFAULT light. Flow:
    //   K1 snapshot the live map (must be non-trivial - otherwise the
    //      invalidation witness below would be vacuous),
    //   K2 refusal forms (NULL / zero-length / non-finite direction, bad
    //      volumes) -> rc 1,
    //   K3 ELEMENT-WISE no-mutation proof: a second full readback must be
    //      byte-identical to K1's (refusals touch no state and no GPU work -
    //      not even the invalidation clear),
    //   K4 successful set to the NEW rational-tilt light (1,0,1) - RAW form,
    //      normalized C-side,
    //   K5 invalidation-policy witness: the live map must now read ALL-LIT
    //      (every texel exactly 1.0 - stale shadows under a new light are
    //      worse than all-lit; mirrors the R100 creation-time clear),
    //   K6/K7 render a dedicated wide-receiver scene from the NEW light POV
    //      and pin the shadow-center probe on the PREDICTED texel via an
    //      independent closed-form oracle for the new direction (same
    //      technique as section H): L2 = normalize(1,0,1) makes shadows
    //      displace by dz*(L.x/L.z, L.y/L.z) = dz*(1,0) - EXACT rational
    //      offsets again; occluder center (0,0,-2) casts onto the receiver
    //      plane z=-6 at (-4,0,-6) (dz=-4); lit point (2,0,-6); background
    //      (0,6,-6) (inside the volume, outside both silhouettes).
    //   K8 restore the default light (raw rational form) so section L runs
    //      under the documented default convention.
    static float kdr[512 * 512];
    int kn1 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(kn1 == 512 * 512, "K snapshot readback count");
    int kpre = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] < 1.0f) kpre++; }
    CHECK(kpre > 0, "K pre-set map non-trivial (J scene recorded shadows)");
    // K2 refusals (fail closed; documented rc form: 1 = refusal).
    CHECK(nh3d_shadow_set_light_3d(NULL) == 1, "K null dir refused");
    const float zeroL[3] = { 0.0f, 0.0f, 0.0f };
    CHECK(nh3d_shadow_set_light_3d(zeroL) == 1, "K zero-length dir refused");
    const float infL[3] = { INFINITY, 0.0f, 0.0f };
    CHECK(nh3d_shadow_set_light_3d(infL) == 1, "K non-finite dir refused");
    CHECK(nh3d_shadow_set_volume_3d(0.0f, 8.0f, 40.0f) == 1, "K half=0 refused");
    CHECK(nh3d_shadow_set_volume_3d(8.0f, 40.0f, 8.0f) == 1, "K far<=near refused");
    CHECK(nh3d_shadow_set_volume_3d(8.0f, -1.0f, 40.0f) == 1, "K near<0 refused");
    // K3 element-wise no-mutation snapshot (full 262144-float compare).
    static float kdr2[512 * 512];
    int kn2 = nh3d_shadow_readback_3d(kdr2, (uint64_t)(512 * 512));
    CHECK(kn2 == 512 * 512, "K snapshot-2 readback count");
    int kdiff = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] != kdr2[k]) kdiff++; }
    CHECK(kdiff == 0, "K refusals left the shadow map byte-identical (no mutation, no clear)");
    // K4 successful set to the new light (raw rational form; C normalizes).
    const float newL[3] = { 1.0f, 0.0f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(newL) == 0, "K set new light rc");
    // K5 invalidation witness: the live map must now be all-lit.
    int kn3 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(kn3 == 512 * 512, "K post-set readback count");
    int knon = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] != 1.0f) knon++; }
    CHECK(knon == 0, "K light change cleared the map to all-lit (invalidation policy)");
    // K6 dedicated wide-receiver scene under the new light.
    static float kverts[2 * 4 * 8];
    static uint16_t kidx[2 * 6];
    add_quad(kverts, kidx, 0, 0, -2.0f, 0.5f, 0);          // mesh 0: occluder
    add_quad(kverts + 32, kidx + 6, 0, 0, -6.0f, 5.0f, 1); // mesh 1: receiver (half 5 covers the -4 shadow center)
    const uint64_t kvoff[2] = { 0, 4 }, kvn[2] = { 4, 4 };
    const uint64_t kioff[2] = { 0, 6 }, kin[2] = { 6, 6 };
    CHECK(nh3d_shadow_render_3d(kverts, 16, kidx, 12, kvoff, kvn, kioff, kin, 2, 1) == 0, "K shadow render rc");
    // Fresh readback AFTER the render (K5's snapshot predates it).
    int kn4 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(kn4 == 512 * 512, "K post-render readback count");
    // K7 closed-form oracle for the NEW direction (independent of the core's
    // matrix path - validates both, same technique as section H).
    const float L2[3] = { 1.0f / sqrtf(2.0f), 0.0f, 1.0f / sqrtf(2.0f) };
    int kt_occ = sh_texel_v(L2, 0.0f, 0.0f, -2.0f, 8.0f);      // occluder texel
    int kt_shc = sh_texel_v(L2, -4.0f, 0.0f, -6.0f, 8.0f);     // shadow-center texel (far plane)
    int kt_lit = sh_texel_v(L2, 2.0f, 0.0f, -6.0f, 8.0f);      // lit receiver texel
    int kt_bg  = sh_texel_v(L2, 0.0f, 6.0f, -6.0f, 8.0f);      // cleared background texel
    float ke_occ  = sh_expected_depth_v(L2, 0.0f, 0.0f, -2.0f, 8.0f, 40.0f);   // ~0.544194
    float ke_recv = sh_expected_depth_v(L2, -4.0f, 0.0f, -6.0f, 8.0f, 40.0f);  // ~0.720971 (receiver's OWN depth there)
    float ke_lit  = sh_expected_depth_v(L2, 2.0f, 0.0f, -6.0f, 8.0f, 40.0f);   // ~0.588388
    float kr_occ = kdr[kt_occ], kr_shc = kdr[kt_shc], kr_lit = kdr[kt_lit], kr_bg = kdr[kt_bg];
    printf("[hdcheck] K newlight occ=%.9f want=%.9f recv=%.9f want=%.9f lit=%.9f want=%.9f bg=%.9f (texels %d/%d/%d/%d)\n",
           (double)kr_occ, (double)ke_occ, (double)kr_shc, (double)ke_recv, (double)kr_lit, (double)ke_lit,
           (double)kr_bg, kt_occ, kt_shc, kt_lit, kt_bg);
    // Structural identity: the shadow-center probe lies on the SAME light ray
    // as the occluder center (offset -4*(1,0,1) parallel to L2), so both land
    // on the SAME texel.
    CHECK(kt_shc == kt_occ, "K shadow-center texel equals occluder texel (same light ray)");
    // Occluder texel matches its expected light depth under the NEW light.
    CHECK(fabsf(kr_occ - ke_occ) <= 0.002f, "K occluder depth matches new-direction oracle");
    // THE SHADOW ASSERT under the new light: the shadow-center texel records
    // the OCCLUDER's depth - strictly below the receiver's own depth there.
    CHECK(kr_shc < ke_recv, "K shadow-center depth below receiver depth (new light)");
    CHECK(kr_shc > 0.0f && kr_shc < 1.0f, "K shadow-center depth inside (0,1)");
    // Lit receiver texel matches its expected depth; ordering holds across
    // texels: occluder depth < lit-receiver depth.
    CHECK(fabsf(kr_lit - ke_lit) <= 0.002f, "K lit receiver depth matches new-direction oracle");
    CHECK(kr_occ < kr_lit, "K occluder depth strictly below lit receiver depth");
    // Cleared background reads exactly 1.0; bounds scan over the full map.
    CHECK(kr_bg == 1.0f, "K background exactly 1.0");
    int koob = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] < 0.0f || kdr[k] > 1.0f) koob++; }
    CHECK(koob == 0, "K all depths within [0,1]");
    // K8 restore the default light (raw rational form; C normalizes) so
    // section L runs under the documented default convention.
    const float defL[3] = { 0.25f, 0.25f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(defL) == 0, "K restore default light rc");
    // L. Post-round-100: CONFIGURABLE ortho volume (explicit parameters).
    // Scene extending BEYOND the default volume in DEPTH: a receiver quad at
    // z=-30 (every point's view distance ~52 > default far 40) plus the
    // standard in-volume occluder at (0,0,-2). Under the DEFAULT light
    // (restored by K8):
    //   L1 default volume: the deep receiver clips ENTIRELY (its center texel
    //      reads cleared 1.0 exactly - documents WHY configurability matters)
    //      while the in-volume occluder still records its R100 oracle depth
    //      and the shadow-center ordering holds;
    //   L2 set_volume(12, 8, 60) succeeds and invalidates (all-lit witness);
    //   L3 re-render under the enlarged volume: the deep receiver now RECORDS
    //      its oracle depth (the headline coverage assert), the occluder and
    //      the shadow-center ordering still hold, and the cleared-fraction
    //      counter strictly drops (coverage witness: the enlarged volume
    //      covers strictly more of the scene);
    //   L4 restore the default volume (hygiene: module state ends at defaults).
    static float lverts[2 * 4 * 8];
    static uint16_t lidx[2 * 6];
    add_quad(lverts, lidx, 0, 0, -2.0f, 0.5f, 0);            // mesh 0: occluder (in-volume)
    add_quad(lverts + 32, lidx + 6, 0, 0, -30.0f, 4.0f, 1);  // mesh 1: deep receiver (beyond default far)
    const uint64_t lvoff[2] = { 0, 4 }, lvn[2] = { 4, 4 };
    const uint64_t lioff[2] = { 0, 6 }, lin[2] = { 6, 6 };
    CHECK(nh3d_shadow_render_3d(lverts, 16, lidx, 12, lvoff, lvn, lioff, lin, 2, 1) == 0, "L default-volume render rc");
    int ln1 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(ln1 == 512 * 512, "L readback count");
    const float Ld[3] = { 0.25f / sqrtf(1.125f), 0.25f / sqrtf(1.125f), 1.0f / sqrtf(1.125f) };
    int lt_deep_d = sh_texel_v(Ld, 0.0f, 0.0f, -30.0f, 8.0f);  // deep-receiver center (default volume)
    int lt_occ_d  = sh_texel_v(Ld, 0.0f, 0.0f, -2.0f, 8.0f);   // occluder texel (default volume)
    int lt_shc_d  = sh_texel_v(Ld, -1.0f, -1.0f, -6.0f, 8.0f); // shadow center (default light)
    float le_occ_d = sh_expected_depth_v(Ld, 0.0f, 0.0f, -2.0f, 8.0f, 40.0f);   // ~0.558926 (R100 value)
    float le_recv_d = sh_expected_depth_v(Ld, -1.0f, -1.0f, -6.0f, 8.0f, 40.0f); // ~0.691508
    printf("[hdcheck] L default-vol deep=%.9f occ=%.9f want=%.9f (texels %d/%d/%d)\n",
           (double)kdr[lt_deep_d], (double)kdr[lt_occ_d], (double)le_occ_d, lt_deep_d, lt_occ_d, lt_shc_d);
    // The deep receiver is ENTIRELY beyond the default far plane: its center
    // texel reads the cleared 1.0 exactly (clip signature - no fragment ever
    // rasterized there).
    CHECK(kdr[lt_deep_d] == 1.0f, "L default volume clips the deep receiver (center texel cleared 1.0)");
    // In-volume geometry still records under the default volume (the clip is
    // volume-specific, not a broken scene).
    CHECK(fabsf(kdr[lt_occ_d] - le_occ_d) <= 0.002f, "L in-volume occluder records under default volume");
    // Shadow-center ordering holds under the default volume too.
    CHECK(lt_shc_d == lt_occ_d, "L shadow-center texel equals occluder texel (default light)");
    CHECK(kdr[lt_shc_d] < le_recv_d, "L shadow-center depth below receiver depth (default volume)");
    int lcl1 = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] == 1.0f) lcl1++; }
    // L2 enlarge the volume (half 12, near 8, far 60) - invalidation clears.
    CHECK(nh3d_shadow_set_volume_3d(12.0f, 8.0f, 60.0f) == 0, "L set volume rc");
    int ln2 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(ln2 == 512 * 512, "L post-set readback count");
    int lnon = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] != 1.0f) lnon++; }
    CHECK(lnon == 0, "L volume change cleared the map to all-lit (invalidation policy)");
    // L3 re-render under the enlarged volume: the deep receiver records.
    CHECK(nh3d_shadow_render_3d(lverts, 16, lidx, 12, lvoff, lvn, lioff, lin, 2, 1) == 0, "L enlarged-volume render rc");
    int ln3 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(ln3 == 512 * 512, "L final readback count");
    int lt_deep_e = sh_texel_v(Ld, 0.0f, 0.0f, -30.0f, 12.0f);  // deep-receiver center (enlarged volume)
    int lt_occ_e  = sh_texel_v(Ld, 0.0f, 0.0f, -2.0f, 12.0f);   // occluder texel (enlarged volume)
    int lt_shc_e  = sh_texel_v(Ld, -1.0f, -1.0f, -6.0f, 12.0f); // shadow center (enlarged volume)
    float le_deep_e = sh_expected_depth_v(Ld, 0.0f, 0.0f, -30.0f, 8.0f, 60.0f);  // ~0.851616
    float le_occ_e  = sh_expected_depth_v(Ld, 0.0f, 0.0f, -2.0f, 8.0f, 60.0f);   // ~0.343962
    float le_recv_e = sh_expected_depth_v(Ld, -1.0f, -1.0f, -6.0f, 8.0f, 60.0f); // ~0.425538
    printf("[hdcheck] L enlarged-vol deep=%.9f want=%.9f occ=%.9f want=%.9f (texels %d/%d/%d)\n",
           (double)kdr[lt_deep_e], (double)le_deep_e, (double)kdr[lt_occ_e], (double)le_occ_e,
           lt_deep_e, lt_occ_e, lt_shc_e);
    // HEADLINE: the deep scene is now fully covered - its center texel records
    // the oracle depth under the configured volume.
    CHECK(fabsf(kdr[lt_deep_e] - le_deep_e) <= 0.002f, "L deep receiver records under enlarged volume (oracle match)");
    // No regression inside the original volume: the occluder still records.
    CHECK(fabsf(kdr[lt_occ_e] - le_occ_e) <= 0.002f, "L occluder records under enlarged volume (oracle match)");
    // Ordering holds under the enlarged volume too.
    CHECK(lt_shc_e == lt_occ_e, "L shadow-center texel equals occluder texel (enlarged volume)");
    CHECK(kdr[lt_shc_e] < le_recv_e, "L shadow-center depth below receiver depth (enlarged volume)");
    // COVERAGE WITNESS: the enlarged volume covers strictly more of the scene
    // (element-wise cleared-fraction counters, never a folded hash).
    int lcl3 = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] == 1.0f) lcl3++; }
    printf("[hdcheck] L cleared default=%d enlarged=%d (of 262144)\n", lcl1, lcl3);
    CHECK(lcl3 < lcl1, "L enlarged volume covers strictly more scene (cleared counter drops)");
    // L4 restore the default volume (module state ends at the round-100
    // defaults - hygiene for any future legs).
    CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "L restore default volume rc");
    // M. Round 102: core-mediated depth-consuming post-FX - DEPTH FOG. Runs
    // LAST (R101 neutrality convention): every assert above stays byte-identical.
    // The fog pass samples the scene depth texture, linearizes each fragment's
    // stored depth to view distance (the engine-convention helper documented in
    // render3d_common.h), computes the LINEAR-ramp factor (CPU-lane
    // rplan_rasterize_fog parity at density 1), and premultiplied-blends the
    // scene color toward the fog color into the scene target. Three parts:
    //   M1 closed-form blend asserts on the occlusion scene: the EXACT R99
    //      readback depths feed the linearization+ramp+blend formulas; the near
    //      probe (factor 0) must stay BYTE-IDENTICAL, the far probe must shift
    //      toward the fog color by the closed-form amount, and the cleared
    //      background (depth exactly 1.0 -> d = zfar) must saturate to pure fog.
    //   M2 refusal forms (negative density / near>=far / NaN / NULL / bad
    //      projection range) -> rc 1 with an ELEMENT-WISE two-snapshot compare
    //      proving the scene target is untouched.
    //   M3 MONOTONICITY along a depth gradient: three concentric camera-facing
    //      quads at view distances 2/5/8 (disjoint visible bands), per-probe
    //      closed-form blend matches AND the L1 fog shift is non-decreasing
    //      with distance.
    // M1 -------------------------------------------------------------------------
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 2, vp, light, 1.0f, 1) == 0, "M occlusion re-draw rc");
    static uint8_t mpa[W * H * 4], mpb[W * H * 4];
    CHECK(nh_composite() == 0, "M pre-fog composite rc");
    CHECK(nh_copy_pixels(mpa, (size_t)n) == 0, "M pre-fog snapshot");
    static float mdr[W * H];
    int mnr = nh3d_depth_readback_3d(mdr, (uint64_t)(W * H));
    CHECK(mnr == W * H, "M depth readback count");
    float mrn = mdr[32 * 64 + 32];   // near quad center (view distance ~2)
    float mrf = mdr[32 * 64 + 50];   // far quad ring (view distance ~6)
    float mrb = mdr[2 * 64 + 2];     // cleared background (exactly 1.0)
    // Depth cross-checks against the scene projection (R99 tolerance).
    float men2 = (m10 * -2.0f + m14) / 2.0f;
    float mef6 = (m10 * -6.0f + m14) / 6.0f;
    CHECK(fabsf(mrn - men2) <= 0.0002f, "M near depth matches projection");
    CHECK(fabsf(mrf - mef6) <= 0.0002f, "M far depth matches projection");
    CHECK(mrb == 1.0f, "M background depth exactly 1.0");
    // Fog parameters: GREEN fog, ramp [3,7] in view distance, density 1 (exact
    // CPU-lane parity). Expected factors: near d~2 -> 0 (below the ramp start);
    // far d~6 -> 0.75; background d=zfar=100 -> clamped 1 (pure fog).
    const float mfg[3] = { 0.0f, 1.0f, 0.0f };
    CHECK(nh3d_postfx_depth_fog_3d(1.0f, 3.0f, 7.0f, 0.1f, 100.0f, mfg) == 0, "M fog pass rc");
    CHECK(nh_composite() == 0, "M post-fog composite rc");
    CHECK(nh_copy_pixels(mpb, (size_t)n) == 0, "M post-fog snapshot");
    // Feed the EXACT readback depths into the independent oracle formulas
    // (linearization -> ramp -> premultiplied blend), never hardcoded factors.
    float mdn = fog_linearize(mrn, 0.1f, 100.0f);
    float mdf = fog_linearize(mrf, 0.1f, 100.0f);
    float mdb = fog_linearize(mrb, 0.1f, 100.0f);
    float mfn = fog_clamp01((mdn - 3.0f) / 4.0f);
    float mff = fog_clamp01((mdf - 3.0f) / 4.0f);
    float mfb = fog_clamp01((mdb - 3.0f) / 4.0f);
    printf("[hdcheck] M fog near d=%.6f f=%.6f far d=%.6f f=%.6f bg d=%.6f f=%.6f\n",
           (double)mdn, (double)mfn, (double)mdf, (double)mff, (double)mdb, (double)mfb);
    // (a1) NEAR: factor 0 -> the pixel must stay BYTE-IDENTICAL (all four
    // channels; the blend with src=(0,0,0,0) is the identity on UNORM storage).
    size_t mni = ((size_t)32 * 64 + 32) * 4;
    int mndiff = 0;
    for (int c = 0; c < 4; c++) { if (mpb[mni + c] != mpa[mni + c]) mndiff++; }
    CHECK(mndiff == 0, "M near pixel byte-identical (fog factor 0)");
    // (a2) FAR: shifted toward the fog color by the CLOSED-FORM amount computed
    // from the snapshot's own scene bytes (self-calibrated, no tile table).
    size_t mfi = ((size_t)32 * 64 + 50) * 4;
    int mfdiff = 0;
    for (int c = 0; c < 3; c++) {
        float fc = (c == 1) ? 1.0f : 0.0f;   // green fog: G=1, R=B=0
        int eb = fog_expect_byte(mff, fc, mpa[mfi + c]);
        int db = (int)mpb[mfi + c] - eb; if (db < 0) db = -db;
        if (db > 1) mfdiff++;
    }
    printf("[hdcheck] M far pre=(%u,%u,%u) post=(%u,%u,%u)\n",
           (unsigned)mpa[mfi + 2], (unsigned)mpa[mfi + 1], (unsigned)mpa[mfi],
           (unsigned)mpb[mfi + 2], (unsigned)mpb[mfi + 1], (unsigned)mpb[mfi]);
    CHECK(mfdiff == 0, "M far pixel matches closed-form fog blend");
    // (a3) BACKGROUND: depth exactly 1.0 linearizes to d = zfar = 100 -> the
    // factor saturates to 1 -> the pixel is PURE fog color (exact bytes).
    size_t mbi = ((size_t)2 * 64 + 2) * 4;
    CHECK(mfb == 1.0f, "M background factor saturates to 1");
    CHECK(mpb[mbi] == 0 && mpb[mbi + 1] == 255 && mpb[mbi + 2] == 0 && mpb[mbi + 3] == 255,
          "M background pixel is pure fog color (exact)");
    // M2 refusals: fail-closed validation BEFORE any GPU work; an element-wise
    // two-snapshot compare proves the scene target is byte-identical across the
    // whole refusal battery (no state mutation, no GPU work - not even a clear).
    static uint8_t mca[W * H * 4], mcb[W * H * 4];
    CHECK(nh_composite() == 0, "M refusal snapshot rc");
    CHECK(nh_copy_pixels(mca, (size_t)n) == 0, "M refusal snapshot copy");
    CHECK(nh3d_postfx_depth_fog_3d(-0.5f, 3.0f, 7.0f, 0.1f, 100.0f, mfg) == 1, "M negative density refused");
    CHECK(nh3d_postfx_depth_fog_3d(1.0f, 7.0f, 3.0f, 0.1f, 100.0f, mfg) == 1, "M fog near>=far refused");
    CHECK(nh3d_postfx_depth_fog_3d(NAN, 3.0f, 7.0f, 0.1f, 100.0f, mfg) == 1, "M NaN density refused");
    const float mfgnan[3] = { 0.0f, NAN, 0.0f };
    CHECK(nh3d_postfx_depth_fog_3d(1.0f, 3.0f, 7.0f, 0.1f, 100.0f, mfgnan) == 1, "M NaN fog color refused");
    CHECK(nh3d_postfx_depth_fog_3d(1.0f, 3.0f, 7.0f, 0.1f, 100.0f, NULL) == 1, "M null fog_rgb refused");
    CHECK(nh3d_postfx_depth_fog_3d(1.0f, 3.0f, 7.0f, 100.0f, 0.1f, mfg) == 1, "M proj near>=far refused");
    CHECK(nh3d_postfx_depth_fog_3d(1.0f, -1.0f, 7.0f, 0.1f, 100.0f, mfg) == 1, "M negative fog near refused");
    CHECK(nh_composite() == 0, "M post-refusal snapshot rc");
    CHECK(nh_copy_pixels(mcb, (size_t)n) == 0, "M post-refusal snapshot copy");
    int mdiff = 0;
    for (size_t k = 0; k < (size_t)W * H * 4; k++) { if (mca[k] != mcb[k]) mdiff++; }
    CHECK(mdiff == 0, "M refusals left the scene target byte-identical");
    // M3 monotonicity along a depth gradient. Three CONCENTRIC camera-facing
    // quads (all gray tile 2) at view distances 2/5/8 with half-sizes chosen so
    // the screen extents are ~0.433/~0.533/~0.633 - strictly increasing, so the
    // nearer quad never covers a farther quad's probe band: probes (32,32),
    // (47,32), (50,32) sit in the Q0/Q1/Q2 visible bands with >= 0.04 NDC
    // margin (extent = half * f / d, f = 1/tan(fovy/2) = 1.7320508). Each
    // camera-facing face records its own constant depth (cross-checked against
    // the projection below). Fog: green, ramp [1,9], density 1 -> expected
    // factors (d-1)/8 ~ 0.125 / 0.5 / 0.875 (strictly increasing).
    static float qverts[3 * 4 * 8];
    static uint16_t qidx[3 * 6];
    add_quad_at(qverts, qidx, 0, 0, 0.0f, 0.0f, -2.0f, 0.5f, 2);
    add_quad_at(qverts + 32, qidx + 6, 0, 0, 0.0f, 0.0f, -5.0f, 1.5386f, 2);
    add_quad_at(qverts + 64, qidx + 12, 0, 0, 0.0f, 0.0f, -8.0f, 2.9242f, 2);
    const uint64_t qvoff[3] = { 0, 4, 8 }, qvn[3] = { 4, 4, 4 };
    const uint64_t qioff[3] = { 0, 6, 12 }, qin[3] = { 6, 6, 6 };
    CHECK(nh3d_draw_mesh_list_3d(qverts, 12, qidx, 18, qvoff, qvn, qioff, qin, 3, vp, light, 1.0f, 1) == 0, "M gradient draw rc");
    CHECK(nh_composite() == 0, "M gradient pre-fog composite rc");
    CHECK(nh_copy_pixels(mpa, (size_t)n) == 0, "M gradient pre-fog snapshot");
    int mqr = nh3d_depth_readback_3d(mdr, (uint64_t)(W * H));
    CHECK(mqr == W * H, "M gradient readback count");
    float qe0 = (m10 * -2.0f + m14) / 2.0f;
    float qe1 = (m10 * -5.0f + m14) / 5.0f;
    float qe2 = (m10 * -8.0f + m14) / 8.0f;
    float qd0 = mdr[32 * 64 + 32], qd1 = mdr[32 * 64 + 47], qd2 = mdr[32 * 64 + 50];
    CHECK(fabsf(qd0 - qe0) <= 0.0002f, "M gradient d=2 depth matches projection");
    CHECK(fabsf(qd1 - qe1) <= 0.0002f, "M gradient d=5 depth matches projection");
    CHECK(fabsf(qd2 - qe2) <= 0.0002f, "M gradient d=8 depth matches projection");
    CHECK(nh3d_postfx_depth_fog_3d(1.0f, 1.0f, 9.0f, 0.1f, 100.0f, mfg) == 0, "M gradient fog rc");
    CHECK(nh_composite() == 0, "M gradient post-fog composite rc");
    CHECK(nh_copy_pixels(mpb, (size_t)n) == 0, "M gradient post-fog snapshot");
    // Per-probe closed-form blend (the EXACT readback depths fed into the
    // oracle formulas) + alpha preservation + the L1-shift monotonicity scan.
    const int qpx[3] = { 32, 47, 50 };
    float qds[3];
    qds[0] = qd0; qds[1] = qd1; qds[2] = qd2;
    float qfs[3], qsh[3];
    int qbad = 0;
    for (int k = 0; k < 3; k++) {
        float fd = fog_linearize(qds[k], 0.1f, 100.0f);
        qfs[k] = fog_clamp01((fd - 1.0f) / 8.0f);
        size_t pi = ((size_t)32 * 64 + (size_t)qpx[k]) * 4;
        int sh = 0;
        for (int c = 0; c < 3; c++) {
            float fc = (c == 1) ? 1.0f : 0.0f;   // green fog: G=1, R=B=0
            int eb = fog_expect_byte(qfs[k], fc, mpa[pi + c]);
            int db = (int)mpb[pi + c] - eb; if (db < 0) db = -db;
            if (db > 1) qbad++;
            int dd = (int)mpb[pi + c] - (int)mpa[pi + c];
            sh += (dd >= 0) ? dd : -dd;
        }
        if (mpb[pi + 3] != 255) qbad++;   // alpha preserved (opaque scene)
        qsh[k] = (float)sh;
    }
    printf("[hdcheck] M gradient f=%.6f/%.6f/%.6f shift=%.0f/%.0f/%.0f\n",
           (double)qfs[0], (double)qfs[1], (double)qfs[2],
           (double)qsh[0], (double)qsh[1], (double)qsh[2]);
    CHECK(qbad == 0, "M gradient probes match closed-form blend (alpha preserved)");
    CHECK(qsh[0] <= qsh[1] && qsh[1] <= qsh[2], "M fog shift non-decreasing along depth gradient");
    // N. Round 103: PCF SOFT SHADOWS - percentage-closer filtering. Runs LAST
    // (R101/R102 neutrality convention): every assert above stays byte-identical.
    // The PCF model (render3d_common.h): factor = box average of the binary
    // textureSampleCompare results over the clamped (2r+1)^2 texel neighborhood
    // (CPU-lane shadow_sample_pcf alignment; radius 0 degenerates to binary).
    // Five parts:
    //   N1 re-render the J-section scene (occluder quad (1,0,-3) hs 0.5,
    //      receiver quad (0,0,-6) hs 2.5 - the default light casts the shadow
    //      centered at (0.25,-0.75), spanning x [-0.25,0.75] / y [-1.25,-0.25]
    //      by the exact rational displacement design) and read back the EXACT
    //      shadow-map depths (the oracle input).
    //   N2 PENUMBRA + MONOTONICITY + EXTREMES through nh3d_shadow_viz_pcf_3d
    //      (one call per probe - no quad overlap): an oracle-driven scan along
    //      y=-0.75, z=-6 selects (a) a 5-point strictly-decreasing r=2 gradient
    //      (bytes must match the closed-form oracle AND decrease strictly -
    //      documented direction: increasing x = lit -> shadow across the LEFT
    //      silhouette boundary), (b) a deep-shadow / deep-lit extreme pair at
    //      r=1 (bytes 0 / 255 EXACTLY - PCF converges at the extremes), (c) a
    //      penumbra probe whose r=1 factor is STRICTLY INTERMEDIATE where the
    //      center-tap-only binary comparison gives 0 or 1 (THE SOFT TEETH),
    //      (d) the r=0 parity witness (single center tap = the binary result
    //      EXACTLY - the CPU precedent's radius-0 property), (e) an r=2 sanity
    //      at the penumbra (kernel size demonstrably changes the result).
    //   N3 MAIN-PIPELINE opt-in: knob ON draws the same scene through the lazy
    //      PCF pipeline variant - deep-extreme pixels IDENTICAL to the binary
    //      frame (convergence), the penumbra pixel DIFFERS with the PCF B
    //      channel strictly intermediate while the binary B channel is 0 or
    //      255; knob OFF redraws BYTE-IDENTICALLY to the first binary frame
    //      (neutrality witness).
    //   N4 refusal battery (set_pcf: enabled outside {0,1} / radius <0 / >2 /
    //      NaN / inf; viz_pcf: radius forms / NULL probes / nprobes 0 and 17)
    //      -> rc 1, with BEHAVIORAL no-mutation proofs (a refused radius leaves
    //      the effective state unchanged: the next draw is byte-identical; a
    //      refused viz leaves the scene target byte-identical).
    //   N5 restore the default state (knob OFF) - hygiene for future legs.
    // The new WGSL (main PCF fragment variant + viz PCF fragment) was
    // PRE-VERIFIED on real Metal via a standalone probe BEFORE shipping (the
    // house abort trap): module parse, the bounded nested tap loops,
    // textureSampleCompare inside the guarded loop body, both pipeline shapes,
    // and the penumbra semantics all validate on real Metal. The probe ALSO
    // caught the dedicated-quad-buffer fix (reusing the round-100 viz buffer
    // would write NULL when the binary viz pass had not run first).
    // N1 -------------------------------------------------------------------------
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "N shadow render rc");
    static float ndr[512 * 512];
    int nnr = nh3d_shadow_readback_3d(ndr, (uint64_t)(512 * 512));
    CHECK(nnr == 512 * 512, "N shadow readback count");
    // N2 oracle-driven probe selection (scan logic documented at the oracles).
    float ngx[5]; float ngf[5];
    int ngfound = 0;
    float nlastf = 2.0f;
    float npenx = 0.0f, npenf = -1.0f;
    float ndepsx = 0.0f, ndepsx_ok = 0.0f;
    float ndeipx = 0.0f, ndeipx_ok = 0.0f;
    for (float x = -0.60f; x <= 0.45f; x += 0.005f) {
        float u, v, rz;
        sh_uv(x, -0.75f, -6.0f, &u, &v, &rz);
        float fu = u * 512.0f, fv = v * 512.0f;
        float du = fabsf(fu - rintf(fu)), dv = fabsf(fv - rintf(fv));
        if (du < 0.01f || dv < 0.01f) continue;   // texel-boundary margin
        float f1 = pcf_oracle(ndr, u, v, rz, 1);
        float f2 = pcf_oracle(ndr, u, v, rz, 2);
        if (f2 < nlastf - 1e-6f && ngfound < 5) {
            ngx[ngfound] = x; ngf[ngfound] = f2; ngfound++;
            nlastf = f2;
        }
        if (f1 > 0.0f && f1 < 1.0f) {
            float dist = fabsf(f1 - 0.5f);
            if (npenf < 0.0f || dist < fabsf(npenf - 0.5f)) { npenx = x; npenf = f1; }
        }
        if (f1 == 0.0f && ndepsx_ok == 0.0f && x >= 0.0f) { ndepsx = x; ndepsx_ok = 1.0f; }
        if (f1 == 1.0f && ndeipx_ok == 0.0f && x <= -0.5f) { ndeipx = x; ndeipx_ok = 1.0f; }
    }
    CHECK(ngfound == 5, "N gradient scan found 5 strictly-decreasing r=2 candidates");
    CHECK(ndepsx_ok == 1.0f, "N deep-shadow candidate found");
    CHECK(ndeipx_ok == 1.0f, "N deep-lit candidate found");
    printf("[hdcheck] N grad(r=2) x/f: ");
    for (int i = 0; i < ngfound; i++) printf("(%.3f,%.4f) ", (double)ngx[i], (double)ngf[i]);
    printf("\n[hdcheck] N pen(r=1)=(%.3f,%.4f) deepsh=%.3f deeplit=%.3f\n",
           (double)npenx, (double)npenf, (double)ndepsx, (double)ndeipx);
    // (a) MONOTONICITY gradient at r=2: measured bytes match the closed-form
    // oracle (+-1 UNORM rounding) AND decrease strictly along the gradient.
    float nmb[5];
    for (int i = 0; i < ngfound; i++) {
        float pr[3] = { ngx[i], -0.75f, -6.0f };
        CHECK(nh3d_shadow_viz_pcf_3d(pr, 1, vp, 2.0f) == 0, "N viz_pcf r=2 rc");
        CHECK(nh_composite() == 0, "N viz_pcf r=2 composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "N viz_pcf r=2 copy rc");
        int ox, oy;
        CHECK(screen_pixel(vp, pr[0], pr[1], pr[2], &ox, &oy) == 1, "N grad probe on screen");
        uint8_t rr = PXC(ox, oy, 2), gg = PXC(ox, oy, 1), bb = PXC(ox, oy, 0);
        CHECK(rr == gg && gg == bb, "N grayscale channels equal");
        nmb[i] = (float)rr;
        float ef = ngf[i] * 255.0f;
        float dd = fabsf((float)rr - ef);
        printf("[hdcheck] N grad r=2 x=%.3f oracle_f=%.4f byte=%.0f (want %.1f)\n",
               (double)ngx[i], (double)ngf[i], (double)rr, (double)ef);
        CHECK(dd <= 1.0f, "N grad byte matches oracle (+-1 UNORM rounding)");
    }
    // Monotonicity teeth: distinct k/25 oracle values are >= 51 bytes apart, so
    // the measured sequence must be STRICTLY decreasing (direction documented:
    // increasing x = lit -> shadow). Mutating this to non-decreasing fires.
    int nmono = 1;
    for (int i = 0; i + 1 < ngfound; i++) { if (!(nmb[i] > nmb[i + 1])) nmono = 0; }
    CHECK(nmono == 1, "N measured r=2 factors strictly decreasing along gradient");
    // (b) EXTREMES at r=1: deep-shadow byte 0 EXACT, deep-lit byte 255 EXACT.
    {
        float pr[3] = { ndepsx, -0.75f, -6.0f };
        CHECK(nh3d_shadow_viz_pcf_3d(pr, 1, vp, 1.0f) == 0, "N viz_pcf deepsh rc");
        CHECK(nh_composite() == 0, "N viz_pcf deepsh composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "N viz_pcf deepsh copy rc");
        int ox, oy;
        CHECK(screen_pixel(vp, pr[0], pr[1], pr[2], &ox, &oy) == 1, "N deepsh on screen");
        printf("[hdcheck] N deepsh r=1 byte=%u (want 0)\n", (unsigned)PXC(ox, oy, 2));
        CHECK(PXC(ox, oy, 2) == 0 && PXC(ox, oy, 1) == 0 && PXC(ox, oy, 0) == 0,
              "N deep-shadow factor converges to 0 exactly");
    }
    {
        float pr[3] = { ndeipx, -0.75f, -6.0f };
        CHECK(nh3d_shadow_viz_pcf_3d(pr, 1, vp, 1.0f) == 0, "N viz_pcf deeplit rc");
        CHECK(nh_composite() == 0, "N viz_pcf deeplit composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "N viz_pcf deeplit copy rc");
        int ox, oy;
        CHECK(screen_pixel(vp, pr[0], pr[1], pr[2], &ox, &oy) == 1, "N deeplit on screen");
        printf("[hdcheck] N deeplit r=1 byte=%u (want 255)\n", (unsigned)PXC(ox, oy, 2));
        CHECK(PXC(ox, oy, 2) == 255 && PXC(ox, oy, 1) == 255 && PXC(ox, oy, 0) == 255,
              "N deep-lit factor converges to 255 exactly");
    }
    // (c) PENUMBRA teeth at r=1: strictly intermediate byte matching the
    // oracle, AND the center-tap-only binary expectation differs from the PCF
    // factor (binary would say fully lit or fully shadowed HERE - the softness
    // is the kernel's doing, not the comparison's). Mutating the intermediate
    // expectation to pure-binary (0 or 255) fires.
    {
        float pr[3] = { npenx, -0.75f, -6.0f };
        CHECK(nh3d_shadow_viz_pcf_3d(pr, 1, vp, 1.0f) == 0, "N viz_pcf pen rc");
        CHECK(nh_composite() == 0, "N viz_pcf pen composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "N viz_pcf pen copy rc");
        int ox, oy;
        CHECK(screen_pixel(vp, pr[0], pr[1], pr[2], &ox, &oy) == 1, "N pen on screen");
        float penbyte = (float)PXC(ox, oy, 2);
        float u, v, rz;
        sh_uv(npenx, -0.75f, -6.0f, &u, &v, &rz);
        int tx = (int)floorf(u * 512.0f);
        int ty = (int)floorf(v * 512.0f);
        float cref = rz - 0.002f;
        float binf = (ndr[ty * 512 + tx] > cref) ? 1.0f : 0.0f;
        float pcf_f = pcf_oracle(ndr, u, v, rz, 1);
        printf("[hdcheck] N pen r=1 x=%.3f center-binary=%.1f pcf=%.4f byte=%.0f (want %.1f)\n",
               (double)npenx, (double)binf, (double)pcf_f, (double)penbyte, (double)(pcf_f * 255.0f));
        CHECK(binf == 0.0f || binf == 1.0f, "N center binary is 0 or 1");
        CHECK(binf != pcf_f, "N PCF factor differs from binary at the penumbra (THE SOFT TEETH)");
        CHECK(pcf_f > 0.0f && pcf_f < 1.0f, "N penumbra factor strictly intermediate");
        CHECK(fabsf(penbyte - pcf_f * 255.0f) <= 1.0f, "N penumbra byte matches oracle (+-1)");
        CHECK(penbyte > 0.0f && penbyte < 255.0f, "N penumbra byte strictly intermediate");
    }
    // (d) r=0 PARITY: the single center tap degenerates to EXACTLY the binary
    // comparison (the CPU precedent's radius-0 parity property).
    {
        float pr[3] = { npenx, -0.75f, -6.0f };
        CHECK(nh3d_shadow_viz_pcf_3d(pr, 1, vp, 0.0f) == 0, "N viz_pcf r=0 rc");
        CHECK(nh_composite() == 0, "N viz_pcf r=0 composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "N viz_pcf r=0 copy rc");
        int ox, oy;
        screen_pixel(vp, pr[0], pr[1], pr[2], &ox, &oy);
        float u, v, rz;
        sh_uv(npenx, -0.75f, -6.0f, &u, &v, &rz);
        int tx = (int)floorf(u * 512.0f);
        int ty = (int)floorf(v * 512.0f);
        float cref = rz - 0.002f;
        float binf = (ndr[ty * 512 + tx] > cref) ? 1.0f : 0.0f;
        printf("[hdcheck] N pen r=0 byte=%u (binary want %.0f)\n",
               (unsigned)PXC(ox, oy, 2), (double)(binf * 255.0f));
        CHECK((float)PXC(ox, oy, 2) == binf * 255.0f, "N r=0 degenerates to the binary result exactly");
    }
    // (e) r=2 sanity at the penumbra: still intermediate, oracle match (the
    // kernel-size parameter demonstrably changes the result).
    {
        float pr[3] = { npenx, -0.75f, -6.0f };
        CHECK(nh3d_shadow_viz_pcf_3d(pr, 1, vp, 2.0f) == 0, "N viz_pcf r=2 pen rc");
        CHECK(nh_composite() == 0, "N viz_pcf r=2 pen composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "N viz_pcf r=2 pen copy rc");
        int ox, oy;
        screen_pixel(vp, pr[0], pr[1], pr[2], &ox, &oy);
        float u, v, rz;
        sh_uv(npenx, -0.75f, -6.0f, &u, &v, &rz);
        float f2 = pcf_oracle(ndr, u, v, rz, 2);
        float ef = f2 * 255.0f;
        float dd = fabsf((float)PXC(ox, oy, 2) - ef);
        printf("[hdcheck] N pen r=2 oracle_f=%.4f byte=%u (want %.1f)\n",
               (double)f2, (unsigned)PXC(ox, oy, 2), (double)ef);
        CHECK(dd <= 1.0f, "N r=2 pen byte matches oracle (+-1)");
        CHECK(PXC(ox, oy, 2) > 0 && PXC(ox, oy, 2) < 255, "N r=2 penumbra still intermediate");
    }
    // N3 MAIN-PIPELINE opt-in -----------------------------------------------------------------
    // Binary frame first (knob OFF - the default path), then the PCF frame
    // (knob ON, radius 1 = the default kernel), then the knob-OFF restore.
    CHECK(nh3d_shadow_set_pcf_3d(0, 1.0f) == 0, "N set_pcf off rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "N bin draw rc");
    CHECK(nh_composite() == 0, "N bin composite rc");
    static uint8_t nfb[W * H * 4];
    CHECK(nh_copy_pixels(nfb, (size_t)n) == 0, "N bin copy rc");
    CHECK(nh3d_shadow_set_pcf_3d(1, 1.0f) == 0, "N set_pcf on rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "N pcf draw rc");
    CHECK(nh_composite() == 0, "N pcf composite rc");
    static uint8_t nfp[W * H * 4];
    CHECK(nh_copy_pixels(nfp, (size_t)n) == 0, "N pcf copy rc");
    // Dedicated pixels: the deep-extreme screen positions (identical between
    // frames - convergence) and the penumbra screen position (differs - the
    // main-pipeline soft teeth). The viz quads above left the scene target
    // overwritten, but each draw below re-renders the full scene (clear_first=1).
    int ndx_, ndy_, nix_, niy_, npx_, npy_;
    CHECK(screen_pixel(vp, ndepsx, -0.75f, -6.0f, &ndx_, &ndy_) == 1, "N deepsh on screen (main)");
    CHECK(screen_pixel(vp, ndeipx, -0.75f, -6.0f, &nix_, &niy_) == 1, "N deeplit on screen (main)");
    CHECK(screen_pixel(vp, npenx, -0.75f, -6.0f, &npx_, &npy_) == 1, "N pen on screen (main)");
    #define NPX(buf, x, y, c) ((buf)[(((size_t)(y) * W + (size_t)(x)) * 4) + (size_t)(c)])
    printf("[hdcheck] N mainpix deepsh bin=(%u,%u,%u) pcf=(%u,%u,%u)\n",
           (unsigned)NPX(nfb,ndx_,ndy_,2),(unsigned)NPX(nfb,ndx_,ndy_,1),(unsigned)NPX(nfb,ndx_,ndy_,0),
           (unsigned)NPX(nfp,ndx_,ndy_,2),(unsigned)NPX(nfp,ndx_,ndy_,1),(unsigned)NPX(nfp,ndx_,ndy_,0));
    printf("[hdcheck] N mainpix deeplit bin=(%u,%u,%u) pcf=(%u,%u,%u)\n",
           (unsigned)NPX(nfb,nix_,niy_,2),(unsigned)NPX(nfb,nix_,niy_,1),(unsigned)NPX(nfb,nix_,niy_,0),
           (unsigned)NPX(nfp,nix_,niy_,2),(unsigned)NPX(nfp,nix_,niy_,1),(unsigned)NPX(nfp,nix_,niy_,0));
    printf("[hdcheck] N mainpix pen bin=(%u,%u,%u) pcf=(%u,%u,%u)\n",
           (unsigned)NPX(nfb,npx_,npy_,2),(unsigned)NPX(nfb,npx_,npy_,1),(unsigned)NPX(nfb,npx_,npy_,0),
           (unsigned)NPX(nfp,npx_,npy_,2),(unsigned)NPX(nfp,npx_,npy_,1),(unsigned)NPX(nfp,npx_,npy_,0));
    // Deep extremes IDENTICAL between frames (factor 0 / 1 both ways) and the
    // binary values are the exact expected bytes (black / blue tile).
    int ndsame = 1, ndisame = 1;
    for (int c = 0; c < 4; c++) {
        if (NPX(nfb,ndx_,ndy_,c) != NPX(nfp,ndx_,ndy_,c)) ndsame = 0;
        if (NPX(nfb,nix_,niy_,c) != NPX(nfp,nix_,niy_,c)) ndisame = 0;
    }
    CHECK(ndsame == 1, "N deep-shadow pixel identical bin vs pcf (convergence)");
    CHECK(ndisame == 1, "N deep-lit pixel identical bin vs pcf (convergence)");
    CHECK(NPX(nfb,ndx_,ndy_,0) == 0 && NPX(nfb,ndx_,ndy_,1) == 0 && NPX(nfb,ndx_,ndy_,2) == 0,
          "N deepsh black (binary)");
    CHECK(NPX(nfb,nix_,niy_,0) == 255, "N deeplit blue tile (binary)");
    // Penumbra pixel DIFFERS and the PCF B channel is strictly intermediate
    // while the binary B channel is 0 or 255 (THE MAIN-PIPELINE SOFT TEETH).
    CHECK(NPX(nfb,npx_,npy_,0) != NPX(nfp,npx_,npy_,0), "N penumbra pixel differs bin vs pcf");
    CHECK(NPX(nfp,npx_,npy_,0) > 0 && NPX(nfp,npx_,npy_,0) < 255, "N pcf penumbra B strictly intermediate");
    CHECK(NPX(nfb,npx_,npy_,0) == 0 || NPX(nfb,npx_,npy_,0) == 255, "N binary penumbra B is 0 or 255");
    // Knob-off restores the binary frame BYTE-IDENTICALLY (neutrality witness:
    // the default path is untouched by the whole PCF lane).
    CHECK(nh3d_shadow_set_pcf_3d(0, 1.0f) == 0, "N set_pcf off2 rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "N bin2 draw rc");
    CHECK(nh_composite() == 0, "N bin2 composite rc");
    static uint8_t nfb2[W * H * 4];
    CHECK(nh_copy_pixels(nfb2, (size_t)n) == 0, "N bin2 copy rc");
    int nfdiff = 0;
    for (size_t k = 0; k < (size_t)W * H * 4; k++) { if (nfb[k] != nfb2[k]) nfdiff++; }
    CHECK(nfdiff == 0, "N knob-off redraw byte-identical to first binary frame");
    // N4 refusals ---------------------------------------------------------------------------
    CHECK(nh3d_shadow_set_pcf_3d(2, 1.0f) == 1, "N set_pcf enabled=2 refused");
    CHECK(nh3d_shadow_set_pcf_3d(-1, 1.0f) == 1, "N set_pcf enabled=-1 refused");
    CHECK(nh3d_shadow_set_pcf_3d(1, -0.5f) == 1, "N set_pcf radius<0 refused");
    CHECK(nh3d_shadow_set_pcf_3d(1, 2.5f) == 1, "N set_pcf radius>2 refused");
    CHECK(nh3d_shadow_set_pcf_3d(1, NAN) == 1, "N set_pcf NaN radius refused");
    CHECK(nh3d_shadow_set_pcf_3d(1, INFINITY) == 1, "N set_pcf inf radius refused");
    float npr1[3] = { 0.0f, 0.0f, -6.0f };
    CHECK(nh3d_shadow_viz_pcf_3d(npr1, 1, vp, -0.5f) == 1, "N viz_pcf radius<0 refused");
    CHECK(nh3d_shadow_viz_pcf_3d(npr1, 1, vp, 2.5f) == 1, "N viz_pcf radius>2 refused");
    CHECK(nh3d_shadow_viz_pcf_3d(npr1, 1, vp, NAN) == 1, "N viz_pcf NaN radius refused");
    CHECK(nh3d_shadow_viz_pcf_3d(NULL, 1, vp, 1.0f) == 1, "N viz_pcf NULL probes refused");
    CHECK(nh3d_shadow_viz_pcf_3d(npr1, 0, vp, 1.0f) == 1, "N viz_pcf nprobes=0 refused");
    CHECK(nh3d_shadow_viz_pcf_3d(npr1, 17, vp, 1.0f) == 1, "N viz_pcf nprobes=17 refused");
    // BEHAVIORAL setter no-mutation: a refused radius leaves the EFFECTIVE
    // state unchanged (the next PCF draw is byte-identical to the prior one -
    // had the refusal mutated the radius/enabled state, the frame would differ).
    CHECK(nh3d_shadow_set_pcf_3d(1, 1.0f) == 0, "N set_pcf on r=1 rc (no-mut setup)");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "N nomut draw A rc");
    CHECK(nh_composite() == 0, "N nomut composite A rc");
    static uint8_t nfa[W * H * 4];
    CHECK(nh_copy_pixels(nfa, (size_t)n) == 0, "N nomut copy A rc");
    CHECK(nh3d_shadow_set_pcf_3d(1, 3.0f) == 1, "N set_pcf r=3 refused (no mutation)");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "N nomut draw B rc");
    CHECK(nh_composite() == 0, "N nomut composite B rc");
    static uint8_t nfb3[W * H * 4];
    CHECK(nh_copy_pixels(nfb3, (size_t)n) == 0, "N nomut copy B rc");
    int nmdiff = 0;
    for (size_t k = 0; k < (size_t)W * H * 4; k++) { if (nfa[k] != nfb3[k]) nmdiff++; }
    CHECK(nmdiff == 0, "N refused radius left effective PCF state unchanged");
    // Viz refusal no-mutation: refused viz calls leave the scene target
    // byte-identical (no GPU work - not even the pass's clear runs). The
    // baseline is nfb3 - the frame ACTUALLY in the scene target at this point
    // (the no-mutation block above left the PCF draw there; comparing against
    // the older nfb2 would be stale). Comparing against a known-good frame
    // closes the "both refusals identically wrong" hole - an ACCEPTED viz
    // would overwrite the scene with its quad frame and differ from nfb3 even
    // if two accepted frames matched each other.
    CHECK(nh3d_shadow_viz_pcf_3d(npr1, 1, vp, 3.0f) == 1, "N viz_pcf r=3 refused");
    CHECK(nh_composite() == 0, "N vizrefusal composite rc");
    static uint8_t nva[W * H * 4];
    CHECK(nh_copy_pixels(nva, (size_t)n) == 0, "N vizrefusal copy rc");
    CHECK(nh3d_shadow_viz_pcf_3d(npr1, 1, vp, NAN) == 1, "N viz_pcf NaN refused (no mutation)");
    CHECK(nh_composite() == 0, "N vizrefusal composite 2 rc");
    static uint8_t nvb[W * H * 4];
    CHECK(nh_copy_pixels(nvb, (size_t)n) == 0, "N vizrefusal copy 2 rc");
    int nvdiff = 0, nvbase = 0;
    for (size_t k = 0; k < (size_t)W * H * 4; k++) {
        if (nva[k] != nvb[k]) nvdiff++;
        if (nva[k] != nfb3[k]) nvbase++;
    }
    CHECK(nvdiff == 0, "N refused viz left scene target byte-identical");
    CHECK(nvbase == 0, "N refused viz scene still equals the pre-refusal frame");
    // N5 restore the default state (knob OFF) - hygiene for any future legs.
    CHECK(nh3d_shadow_set_pcf_3d(0, 1.0f) == 0, "N restore default rc");
    // O. Round 104: the remaining hardcoded depth-state knobs - COMPARISON
    // BIAS + LIGHT EYE DISTANCE. Runs LAST (R101/R102/R103 neutrality
    // convention): every assert above stays byte-identical. Both knobs
    // initialize to the round-100 constants (bias 0.002 / eye 24) and nothing
    // above calls the setters, so the standing baseline holds by construction;
    // this section proves the knobs are LOAD-BEARING (behavior changes under
    // non-default values) and that restoring the defaults is byte-identical.
    //   O1 bias behavior on the MAIN binary pipeline (J scene):
    //      O1a fresh shadow render + default-bias frame A (baseline);
    //      O1b LARGE bias 0.05: the self-pixel witness stays lit (self-
    //          comparison headroom GROWS), the deep extremes keep their exact
    //          bytes, and the full-frame diff is COUNTED and printed (honest
    //          reporting: silhouette-edge texels whose stored depth sits within
    //          the bias delta of the receiver reference MAY flip shadowed->lit;
    //          deep shadows cannot - the J scene's occluder-receiver separation
    //          ~0.13 exceeds the 0.05 reference shift);
    //      O1c bias 0.0 (unbiased): MEASURED self-comparison behavior - the
    //          occluder-footprint acne count is computed self-calibratingly
    //          (footprint = the baseline frame's own red-tile pixels) and the
    //          observed value drives the assertion (see the measured-value
    //          note in the script header);
    //      O1d default restore: frame byte-identical to A (neutrality witness).
    //   O2 bias refusals -> rc 1 + behavioral no-mutation (the post-refusal
    //      redraw is byte-identical to the restored-default frame).
    //   O3 eye distance: closed-form oracle at d=30 on the J scene (texel
    //      positions are eye-INDEPENDENT - the s/u basis is orthogonal to L -
    //      only depths move), invalidation witness (all-lit clear), then the
    //      CLIP signature at d=9 on a dedicated scene (a near-camera quad at
    //      z=+2 clips while the occluder records - the Z-signature like R101's
    //      volume leg), refusals with an ELEMENT-WISE two-snapshot no-mutation
    //      proof, restore.
    //   O4 viz-lane bias plumbing: the binary viz self-probe stays 255 under a
    //      large bias (the viz shader reads the BiasU uniform per call).
    const float OL[3] = { 0.25f / sqrtf(1.125f), 0.25f / sqrtf(1.125f), 1.0f / sqrtf(1.125f) };
    // O1a baseline -------------------------------------------------------------------------
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "O shadow render rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "O bin draw A rc");
    CHECK(nh_composite() == 0, "O composite A rc");
    static uint8_t oba[W * H * 4];
    CHECK(nh_copy_pixels(oba, (size_t)n) == 0, "O copy A rc");
    #define OPXC(buf, x, y, c) ((buf)[(((size_t)(y) * W + (size_t)(x)) * 4) + (size_t)(c)])
    uint8_t ojsA = OPXC(oba, 34, 38, 0), ojlA = OPXC(oba, 50, 18, 0);
    uint8_t oorA = OPXC(oba, 50, 32, 2), oobA = OPXC(oba, 50, 32, 0);
    CHECK(ojsA == 0, "O baseline shadowed receiver black");
    CHECK(ojlA == 255, "O baseline lit receiver blue tile");
    CHECK(oorA > 150 && (int)oorA - (int)oobA > 100, "O baseline self-pixel lit (default bias)");
    // O1b LARGE bias 0.05 ------------------------------------------------------------------
    CHECK(nh3d_shadow_set_bias_3d(0.05f) == 0, "O set bias 0.05 rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "O bin draw B rc");
    CHECK(nh_composite() == 0, "O composite B rc");
    static uint8_t obb[W * H * 4];
    CHECK(nh_copy_pixels(obb, (size_t)n) == 0, "O copy B rc");
    uint8_t oorB = OPXC(obb, 50, 32, 2), oobB = OPXC(obb, 50, 32, 0);
    // The self-pixel witness STAYS lit under the large bias (headroom grows:
    // cref = rz - 0.05 sits further below the surface's own recorded depth).
    CHECK(oorB > 150 && (int)oorB - (int)oobB > 100, "O large-bias self-pixel still lit (headroom grows)");
    // Deep extremes keep their exact bytes (separation ~0.13 > 0.05 shift).
    CHECK(OPXC(obb, 34, 38, 0) == 0 && OPXC(obb, 34, 38, 1) == 0 && OPXC(obb, 34, 38, 2) == 0,
          "O large-bias deep-shadow pixel still black");
    CHECK(OPXC(obb, 50, 18, 0) == 255, "O large-bias deep-lit pixel still blue tile");
    // HONEST REPORTING: the full-frame diff counts the silhouette-edge texels
    // whose stored depth sits within the bias delta of the reference (they may
    // flip shadowed->lit); printed, never asserted away.
    int obdiff = 0;
    for (size_t k = 0; k < (size_t)W * H * 4; k++) { if (oba[k] != obb[k]) obdiff++; }
    printf("[hdcheck] O bias 0.05 framediff=%d self=(%u,%u) deepsh=(%u) deeplit=(%u)\n",
           obdiff, (unsigned)oorB, (unsigned)oobB, (unsigned)OPXC(obb, 34, 38, 0), (unsigned)OPXC(obb, 50, 18, 0));
    // O1c bias 0.0 (unbiased) - MEASURED self-comparison behavior -------------------------
    CHECK(nh3d_shadow_set_bias_3d(0.0f) == 0, "O set bias 0 rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "O bin draw C rc");
    CHECK(nh_composite() == 0, "O composite C rc");
    static uint8_t obc[W * H * 4];
    CHECK(nh_copy_pixels(obc, (size_t)n) == 0, "O copy C rc");
    // Self-calibrating acne counter: the occluder's screen footprint is the
    // BASELINE frame's own red-tile pixels (no hardcoded region); within that
    // footprint, count pixels the unbiased frame darkened to black (factor 0 =
    // the surface comparing against its own recorded depth and losing - THE
    // acne signature). At the default bias the footprint has zero such pixels
    // (the O1a witness); at bias 0 the measurement decides.
    int ofp = 0, oacne = 0;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            uint8_t br = OPXC(oba, x, y, 2), bb = OPXC(oba, x, y, 0);
            if (br > 150 && (int)br - (int)bb > 100) {   // baseline: occluder visible
                ofp++;
                if (OPXC(obc, x, y, 0) == 0 && OPXC(obc, x, y, 1) == 0 && OPXC(obc, x, y, 2) == 0) oacne++;
            }
        }
    }
    printf("[hdcheck] O bias 0 acne: footprint=%d darkened=%d selfpixel=(%u,%u)\n",
           ofp, oacne, (unsigned)OPXC(obc, 50, 32, 2), (unsigned)OPXC(obc, 50, 32, 0));
    CHECK(ofp > 0, "O occluder footprint non-empty (baseline self-calibration)");
    // Assertion per the MEASURED behavior (script header records the first-green
    // value): the unbiased comparison must measurably change the self-comparison
    // outcome SOMEWHERE on this scene - either acne appears inside the footprint
    // (darkened > 0) or the single self-pixel flips shadowed. If NEITHER fires
    // on real hardware the honest fallback is documented in the header instead
    // of forcing a weak assertion.
    CHECK(oacne > 0 || (OPXC(obc, 50, 32, 2) <= 150), "O bias 0 measurably changes self-comparison (acne observable)");
    // O1d default restore -------------------------------------------------------------------
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "O restore bias rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "O bin draw D rc");
    CHECK(nh_composite() == 0, "O composite D rc");
    static uint8_t obd[W * H * 4];
    CHECK(nh_copy_pixels(obd, (size_t)n) == 0, "O copy D rc");
    int oddiff = 0;
    for (size_t k = 0; k < (size_t)W * H * 4; k++) { if (oba[k] != obd[k]) oddiff++; }
    CHECK(oddiff == 0, "O default-bias restore byte-identical to baseline (neutrality witness)");
    // O2 bias refusals ----------------------------------------------------------------------
    CHECK(nh3d_shadow_set_bias_3d(-0.001f) == 1, "O set bias negative refused");
    CHECK(nh3d_shadow_set_bias_3d(0.11f) == 1, "O set bias >0.1 refused");
    CHECK(nh3d_shadow_set_bias_3d(NAN) == 1, "O set bias NaN refused");
    CHECK(nh3d_shadow_set_bias_3d(INFINITY) == 1, "O set bias inf refused");
    // Behavioral no-mutation: a refusal leaves the effective bias unchanged -
    // the next draw is byte-identical to the restored-default frame (had a
    // refusal mutated the bias, the frame would differ).
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "O nomut draw rc");
    CHECK(nh_composite() == 0, "O nomut composite rc");
    static uint8_t obe[W * H * 4];
    CHECK(nh_copy_pixels(obe, (size_t)n) == 0, "O nomut copy rc");
    int omdiff = 0;
    for (size_t k = 0; k < (size_t)W * H * 4; k++) { if (obd[k] != obe[k]) omdiff++; }
    CHECK(omdiff == 0, "O refused biases left effective state unchanged");
    // O3 eye distance -----------------------------------------------------------------------
    // O3a oracle at d=30 on the J scene: the setter invalidates (all-lit), the
    // re-render records the NEW oracle depths at the SAME texels (eye-distance
    // independence of the s/u basis).
    CHECK(nh3d_shadow_set_eye_dist_3d(30.0f) == 0, "O set eye dist 30 rc");
    int one1 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(one1 == 512 * 512, "O post-set readback count");
    int onon = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] != 1.0f) onon++; }
    CHECK(onon == 0, "O eye change cleared the map to all-lit (invalidation policy)");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "O d30 render rc");
    int one2 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(one2 == 512 * 512, "O d30 readback count");
    int ot_occ = sh_texel_v(OL, 1.0f, 0.0f, -3.0f, 8.0f);        // occluder center (eye-independent)
    int ot_shc = sh_texel_v(OL, 0.25f, -0.75f, -6.0f, 8.0f);     // shadow center (same light ray)
    float oe_occ30 = sh_expected_depth_d(OL, 1.0f, 0.0f, -3.0f, 30.0f, 8.0f, 40.0f);  // ~0.768523
    float oe_recv30 = sh_expected_depth_d(OL, 0.25f, -0.75f, -6.0f, 30.0f, 8.0f, 40.0f); // ~0.867960
    printf("[hdcheck] O d30 occ=%.9f want=%.9f recv_own=%.9f want=%.9f (texels %d/%d)\n",
           (double)kdr[ot_occ], (double)oe_occ30, (double)kdr[ot_shc], (double)oe_recv30, ot_occ, ot_shc);
    CHECK(fabsf(kdr[ot_occ] - oe_occ30) <= 0.002f, "O d30 occluder depth matches eye-parameterized oracle");
    CHECK(ot_shc == ot_occ, "O shadow-center texel equals occluder texel (eye-distance independent)");
    CHECK(kdr[ot_shc] < oe_recv30, "O d30 shadow-center depth below receiver depth (oracle)");
    // O3b CLIP signature at d=9: dedicated scene - a near-camera quad at z=+2
    // (view distance 9 - dot(P,L) ~ 7.11 < near 8 -> CLIPS) beside the standard
    // occluder at (0,0,-2) (view distance ~10.89 -> RECORDS). Same technique as
    // R101's volume leg: the clipped geometry's center texel reads cleared 1.0
    // exactly while the in-range geometry records its oracle depth.
    static float overts[2 * 4 * 8];
    static uint16_t ovidx[2 * 6];
    add_quad(overts, ovidx, 0, 0, 2.0f, 0.5f, 0);             // mesh 0: near-camera quad (z=+2)
    add_quad(overts + 32, ovidx + 6, 0, 0, -2.0f, 0.5f, 1);   // mesh 1: occluder (z=-2)
    const uint64_t ovoff[2] = { 0, 4 }, ovn[2] = { 4, 4 };
    const uint64_t oioff[2] = { 0, 6 }, oin[2] = { 6, 6 };
    // Baseline at the DEFAULT eye distance: BOTH record (the near-camera quad
    // is in-volume at d=24: view distance ~22.11).
    CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "O set eye dist 24 rc");
    CHECK(nh3d_shadow_render_3d(overts, 16, ovidx, 12, ovoff, ovn, oioff, oin, 2, 1) == 0, "O d24 scene render rc");
    int one3 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(one3 == 512 * 512, "O d24 readback count");
    int ot_near = sh_texel_v(OL, 0.0f, 0.0f, 2.0f, 8.0f);
    int ot_occ2 = sh_texel_v(OL, 0.0f, 0.0f, -2.0f, 8.0f);
    float oe_near24 = sh_expected_depth_d(OL, 0.0f, 0.0f, 2.0f, 24.0f, 8.0f, 40.0f);  // ~0.441074
    printf("[hdcheck] O d24 near=%.9f want=%.9f (texel %d)\n",
           (double)kdr[ot_near], (double)oe_near24, ot_near);
    CHECK(fabsf(kdr[ot_near] - oe_near24) <= 0.002f, "O d24 near-camera quad records (baseline coverage)");
    // Now shrink the eye to d=9 (accepted: strictly between near 8 and far 40):
    // the near-camera quad falls BEHIND the near plane and clips.
    CHECK(nh3d_shadow_set_eye_dist_3d(9.0f) == 0, "O set eye dist 9 rc");
    int one4 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(one4 == 512 * 512, "O d9 pre-render readback count");
    int onon2 = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] != 1.0f) onon2++; }
    CHECK(onon2 == 0, "O d9 eye change cleared the map to all-lit (invalidation policy)");
    CHECK(nh3d_shadow_render_3d(overts, 16, ovidx, 12, ovoff, ovn, oioff, oin, 2, 1) == 0, "O d9 scene render rc");
    int one5 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(one5 == 512 * 512, "O d9 readback count");
    float oe_occ9 = sh_expected_depth_d(OL, 0.0f, 0.0f, -2.0f, 9.0f, 8.0f, 40.0f);   // ~0.090176
    printf("[hdcheck] O d9 near_texel=%.9f (want 1.0 clip) occ=%.9f want=%.9f\n",
           (double)kdr[ot_near], (double)kdr[ot_occ2], (double)oe_occ9);
    // CLIP SIGNATURE: the near-camera quad's center texel reads the cleared 1.0
    // exactly (no fragment ever rasterized there - view distance ~7.11 < near 8).
    CHECK(kdr[ot_near] == 1.0f, "O d9 near-camera quad clips (center texel cleared 1.0)");
    // In-range geometry still records under the moved eye (the clip is
    // eye-distance-specific, not a broken scene).
    CHECK(fabsf(kdr[ot_occ2] - oe_occ9) <= 0.002f, "O d9 occluder records (eye-parameterized oracle match)");
    // O3c refusals: element-wise two-snapshot no-mutation proof (the K-section
    // technique - refusals touch no state and no GPU work, not even the clear).
    static float odr2[512 * 512];
    int one6 = nh3d_shadow_readback_3d(kdr, (uint64_t)(512 * 512));
    CHECK(one6 == 512 * 512, "O refusal snapshot-1 count");
    CHECK(nh3d_shadow_set_eye_dist_3d(0.0f) == 1, "O set eye dist 0 refused");
    CHECK(nh3d_shadow_set_eye_dist_3d(-5.0f) == 1, "O set eye dist negative refused");
    CHECK(nh3d_shadow_set_eye_dist_3d(8.0f) == 1, "O set eye dist ==near refused");
    CHECK(nh3d_shadow_set_eye_dist_3d(40.0f) == 1, "O set eye dist ==far refused");
    CHECK(nh3d_shadow_set_eye_dist_3d(50.0f) == 1, "O set eye dist >far refused");
    CHECK(nh3d_shadow_set_eye_dist_3d(NAN) == 1, "O set eye dist NaN refused");
    CHECK(nh3d_shadow_set_eye_dist_3d(INFINITY) == 1, "O set eye dist inf refused");
    int one7 = nh3d_shadow_readback_3d(odr2, (uint64_t)(512 * 512));
    CHECK(one7 == 512 * 512, "O refusal snapshot-2 count");
    int oediff = 0;
    for (int k = 0; k < 512 * 512; k++) { if (kdr[k] != odr2[k]) oediff++; }
    CHECK(oediff == 0, "O refusals left the shadow map byte-identical (no mutation, no clear)");
    // O3d restore the default eye distance (hygiene: module state ends at the
    // round-100 defaults).
    CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "O restore eye dist rc");
    // O4 viz-lane bias plumbing: the binary viz self-probe (occluder center)
    // reads 255 under the DEFAULT bias (the R100 Phase-B witness shape) AND
    // under a large bias (headroom grows - the viz shader reads the BiasU
    // uniform per call, proving the knob reaches the viz lane too).
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "O viz shadow render rc");
    float oself[3] = { 1.0f, 0.0f, -3.0f };
    int oox, ooy;
    CHECK(screen_pixel(vp, oself[0], oself[1], oself[2], &oox, &ooy) == 1, "O self-probe on screen");
    CHECK(nh3d_shadow_viz_3d(oself, 1, vp) == 0, "O viz default-bias rc");
    CHECK(nh_composite() == 0, "O viz composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "O viz copy rc");
    printf("[hdcheck] O viz self-probe default-bias byte=%u\n", (unsigned)PXC(oox, ooy, 2));
    CHECK(PXC(oox, ooy, 2) == 255 && PXC(oox, ooy, 1) == 255 && PXC(oox, ooy, 0) == 255,
          "O viz self-probe 255 under default bias (bias witness)");
    CHECK(nh3d_shadow_set_bias_3d(0.05f) == 0, "O set bias 0.05 (viz) rc");
    CHECK(nh3d_shadow_viz_3d(oself, 1, vp) == 0, "O viz large-bias rc");
    CHECK(nh_composite() == 0, "O viz large-bias composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "O viz large-bias copy rc");
    printf("[hdcheck] O viz self-probe bias-0.05 byte=%u\n", (unsigned)PXC(oox, ooy, 2));
    CHECK(PXC(oox, ooy, 2) == 255, "O viz self-probe still 255 under large bias");
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "O restore bias (viz) rc");
    // P. Post-round-104: SHADOW-MAP RESOLUTION configurability (the R104 gap-
    // analysis top item). Runs LAST (R101/R102/R103/R104 neutrality convention):
    // every assert above stays byte-identical. The knob recreates the shadow
    // texture + view at a new extent, rebuilds EVERY bind group that captures
    // the view BEFORE any draw can observe the new state (rollback-safe), resets
    // the readback staging lane, and clears the new target all-lit (invalidation
    // policy). At the start of this section ALL FOUR capturing lanes are live
    // from the sections above (main g_3d_bg from D; binary viz g_3d_svbg from I;
    // PCF main g_3d_pcfbg from N3; viz-PCF g_3d_svp_bg from N2), so the first
    // resize exercises the FULL rebuild surface - and every later draw/viz in
    // this section draws through a REBUILT bind group (the stale-handle trap
    // witness: a stale view would abort or mis-sample here). Eight parts:
    //   P0 snapshot the live 512 map (J scene under full default state - the
    //      round-trip baseline for P8),
    //   P1 resize 512 -> 256: rc 0, readback count 256^2 (staging reset +
    //      state-driven total), ALL-LIT invalidation witness, re-render + the
    //      R100-style oracle ordering at 256 texels (resolution-parameterized
    //      sh_texel_r; structural identity shadow-center == occluder texel),
    //   P2 PENUMBRA SCALING WITNESS (the quality-tuning proof): at each of
    //      256/512/1024, render the J scene and scan the r=1 strictly-
    //      intermediate band (pcf_band_scan); the world-space band width must
    //      STRICTLY DECREASE with resolution (~2 * 16/res texels - a baked
    //      1/512 texel field would make all three widths identical), and three
    //      GPU-measured probes per resolution must read bytes matching their
    //      own resolution's oracle within +-1 AND strictly intermediate,
    //   P3 MAIN-PIPELINE pickup at 256: the binary draw's deep-extreme pixels
    //      exact (shadowed black / lit blue tile) through the REBUILT g_3d_bg,
    //      and the PCF variant's deep extremes IDENTICAL (convergence at the
    //      new resolution - the rebuilt g_3d_pcfbg draws correctly),
    //   P4 BINARY VIZ pickup at 256: shadow-center probe 0 / self-probe 255
    //      through the REBUILT g_3d_svbg,
    //   P5 refusal battery (0 / 127 / 2049 / -1 / INT_MAX -> rc 1) with an
    //      ELEMENT-WISE two-snapshot no-mutation proof of the full map,
    //   P6 NPOT sanity 384 (arbitrary-domain claim witness): rc 0, count 384^2,
    //      oracle ordering at 384 texels,
    //   P7 equal-value FULL RESET at 384 (predictable-set semantics: the map
    //      clears to all-lit even when the value is unchanged),
    //   P8 restore 512 + re-render: ELEMENT-WISE BYTE-IDENTICAL to the P0
    //      snapshot (the full round-trip fidelity witness).
    // The resize lifecycle was PRE-VERIFIED on real Metal via a standalone
    // probe BEFORE wiring (texture recreation incl. NPOT extents, bind-group
    // rebuild order, release order, draw-after-resize sampling, staging reset,
    // repeated churn 256/1024/384/512/128 - all green; see the header record).
    // P0 -------------------------------------------------------------------------
    static float psnap[512 * 512];
    int pn0 = nh3d_shadow_readback_3d(psnap, (uint64_t)(512 * 512));
    CHECK(pn0 == 512 * 512, "P0 snapshot count");
    int ppre = 0;
    for (int k = 0; k < 512 * 512; k++) { if (psnap[k] < 1.0f) ppre++; }
    CHECK(ppre > 0, "P0 pre-resize map non-trivial (J scene recorded shadows)");
    // P1 resize to 256 -------------------------------------------------------------------
    CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "P set res 256 rc");
    static float pbig[1024 * 1024];
    int pn1 = nh3d_shadow_readback_3d(pbig, (uint64_t)(256 * 256));
    CHECK(pn1 == 256 * 256, "P post-resize readback count 256^2 (staging reset + state total)");
    int pnnon = 0;
    for (int k = 0; k < 256 * 256; k++) { if (pbig[k] != 1.0f) pnnon++; }
    CHECK(pnnon == 0, "P resize cleared the new map to all-lit (invalidation policy)");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P 256 render rc");
    int pn2 = nh3d_shadow_readback_3d(pbig, (uint64_t)(256 * 256));
    CHECK(pn2 == 256 * 256, "P 256 post-render readback count");
    int pt256_occ = sh_texel_r(256, 1.0f, 0.0f, -3.0f);        // J occluder center
    int pt256_shc = sh_texel_r(256, 0.25f, -0.75f, -6.0f);     // J shadow center (same light ray)
    float pe256_occ = sh_expected_depth(1.0f, 0.0f, -3.0f);    // ~0.581022
    float pe256_recv = sh_expected_depth(0.25f, -0.75f, -6.0f);// ~0.680459
    printf("[hdcheck] P 256 occ=%.9f want=%.9f recv_own=%.9f (texels %d/%d)\n",
           (double)pbig[pt256_occ], (double)pe256_occ, (double)pe256_recv, pt256_occ, pt256_shc);
    CHECK(fabsf(pbig[pt256_occ] - pe256_occ) <= 0.002f, "P 256 occluder depth matches oracle");
    CHECK(pt256_shc == pt256_occ, "P 256 shadow-center texel equals occluder texel (structural identity)");
    CHECK(pbig[pt256_shc] < pe256_recv, "P 256 shadow-center depth below receiver depth");
    CHECK(pbig[pt256_occ] > 0.0f && pbig[pt256_occ] < 1.0f, "P 256 occluder depth inside (0,1)");
    // P2 penumbra scaling witness --------------------------------------------------------
    // Band widths at 256/512/1024 (the map for each resolution is rendered
    // fresh; the 256 map from P1 is reused for the 256 scan).
    float b256lo = 0.0f, b256hi = 0.0f, b512lo = 0.0f, b512hi = 0.0f, b1024lo = 0.0f, b1024hi = 0.0f;
    float w256 = pcf_band_scan(pbig, 256, &b256lo, &b256hi);
    CHECK(w256 > 0.0f, "P 256 penumbra band found");
    CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "P set res 512 rc");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P 512 render rc");
    int pn3 = nh3d_shadow_readback_3d(pbig, (uint64_t)(512 * 512));
    CHECK(pn3 == 512 * 512, "P 512 readback count");
    float w512 = pcf_band_scan(pbig, 512, &b512lo, &b512hi);
    CHECK(w512 > 0.0f, "P 512 penumbra band found");
    CHECK(nh3d_shadow_set_resolution_3d(1024) == 0, "P set res 1024 rc");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P 1024 render rc");
    int pn4 = nh3d_shadow_readback_3d(pbig, (uint64_t)(1024 * 1024));
    CHECK(pn4 == 1024 * 1024, "P 1024 readback count (upper-domain sanity)");
    float w1024 = pcf_band_scan(pbig, 1024, &b1024lo, &b1024hi);
    CHECK(w1024 > 0.0f, "P 1024 penumbra band found");
    printf("[hdcheck] P band widths: 256=%.4f [%.3f,%.3f] 512=%.4f [%.3f,%.3f] 1024=%.4f [%.3f,%.3f]\n",
           (double)w256, (double)b256lo, (double)b256hi, (double)w512, (double)b512lo, (double)b512hi,
           (double)w1024, (double)b1024lo, (double)b1024hi);
    // THE SCALING WITNESS: at fixed radius the world-space band width scales as
    // 1/resolution - strictly decreasing (a baked 1/512 texel field would make
    // all three widths identical; the 1.5x floor between 256 and 1024 tolerates
    // the scan grid's +-2-step measurement error against the true 4x ratio).
    CHECK(w256 > w512 && w512 > w1024, "P penumbra band width strictly decreases with resolution (texel density flows into PCFP.texel)");
    CHECK(w256 > 1.5f * w1024, "P band-width ratio witnesses the 1/resolution scaling (256 vs 1024)");
    // GPU-measured probes per resolution: three probes evenly spaced inside the
    // band; each byte must match ITS OWN resolution's oracle within +-1 AND be
    // strictly intermediate (the rebuilt viz-PCF bind group samples the new
    // texture at the new texel size).
    CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "P set res 256 (measure) rc");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P 256 measure render rc");
    int pn5 = nh3d_shadow_readback_3d(pbig, (uint64_t)(256 * 256));
    CHECK(pn5 == 256 * 256, "P 256 measure readback count");
    float prlo[3], prhi[3];
    prlo[0] = b256lo; prhi[0] = b256hi;
    prlo[1] = b512lo; prhi[1] = b512hi;
    prlo[2] = b1024lo; prhi[2] = b1024hi;
    int pres_list[3] = { 256, 512, 1024 };
    for (int rr = 0; rr < 3; rr++) {
        int rres = pres_list[rr];
        if (rres != 256) {
            CHECK(nh3d_shadow_set_resolution_3d(rres) == 0, "P measure set res rc");
            CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P measure render rc");
            int pmc = nh3d_shadow_readback_3d(pbig, (uint64_t)(rres * rres));
            CHECK(pmc == rres * rres, "P measure readback count");
        }
        for (int q = 0; q < 3; q++) {
            float pxw = prlo[rr] + (prhi[rr] - prlo[rr]) * (0.25f + 0.25f * (float)q);
            float u, v, rz;
            sh_uv(pxw, -0.75f, -6.0f, &u, &v, &rz);
            float fexp = pcf_oracle_r(pbig, rres, u, v, rz, 1);
            float probes3[3] = { pxw, -0.75f, -6.0f };
            int spx, spy;
            CHECK(screen_pixel(vp, pxw, -0.75f, -6.0f, &spx, &spy) == 1, "P measure probe on screen");
            CHECK(nh3d_shadow_viz_pcf_3d(probes3, 1, vp, 1.0f) == 0, "P measure viz_pcf rc");
            CHECK(nh_composite() == 0, "P measure composite rc");
            CHECK(nh_copy_pixels(px, (size_t)n) == 0, "P measure copy rc");
            int byte_measured = (int)PXC(spx, spy, 2);
            int byte_want = (int)lrintf(255.0f * fexp);
            int db = byte_measured - byte_want; if (db < 0) db = -db;
            printf("[hdcheck] P r=%d x=%.3f oracle_f=%.4f byte=%d want=%d\n",
                   rres, (double)pxw, (double)fexp, byte_measured, byte_want);
            CHECK(db <= 1, "P measured penumbra byte matches own-resolution oracle (+-1)");
            CHECK(byte_measured > 0 && byte_measured < 255, "P measured penumbra byte strictly intermediate");
        }
    }
    // P3 main-pipeline pickup at 256 ------------------------------------------------------
    CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "P set res 256 (main) rc");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P main shadow render rc");
    // Binary draw through the REBUILT g_3d_bg: the J section's deep-extreme
    // pixels stay EXACT at the new resolution (shadowed black / lit blue tile).
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "P main draw rc");
    CHECK(nh_composite() == 0, "P main composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "P main copy rc");
    uint8_t pjs = PXC(34, 38, 0), pjsg = PXC(34, 38, 1), pjsg2 = PXC(34, 38, 2);
    uint8_t pjl = PXC(50, 18, 0), pjlg = PXC(50, 18, 1), pjlr = PXC(50, 18, 2);
    printf("[hdcheck] P main@256 shadowed=(%u,%u,%u) lit=(%u,%u,%u)\n",
           (unsigned)pjsg2, (unsigned)pjsg, (unsigned)pjs, (unsigned)pjlr, (unsigned)pjlg, (unsigned)pjl);
    CHECK(pjs == 0 && pjsg == 0 && pjsg2 == 0, "P binary main @256 shadowed receiver reads black (rebuilt g_3d_bg)");
    CHECK(pjl == 255 && pjlg == 0 && pjlr == 0, "P binary main @256 lit receiver reads blue tile");
    // PCF variant through the REBUILT g_3d_pcfbg: deep extremes CONVERGE to the
    // same exact bytes (factor 0/1 far from the boundary at any resolution).
    CHECK(nh3d_shadow_set_pcf_3d(1, 1.0f) == 0, "P pcf on rc");
    CHECK(nh3d_draw_mesh_list_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, vp, light, 1.0f, 1) == 0, "P pcf draw rc");
    CHECK(nh_composite() == 0, "P pcf composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "P pcf copy rc");
    uint8_t ppc_s = PXC(34, 38, 0), ppc_l = PXC(50, 18, 0);
    printf("[hdcheck] P pcf@256 shadowedB=%u litB=%u\n", (unsigned)ppc_s, (unsigned)ppc_l);
    CHECK(ppc_s == 0 && ppc_l == 255, "P PCF main @256 deep extremes converge (rebuilt g_3d_pcfbg)");
    CHECK(nh3d_shadow_set_pcf_3d(0, 1.0f) == 0, "P pcf off rc");
    // P4 binary viz pickup at 256 ----------------------------------------------------------
    // Shadow-center probe reads 0 / occluder self-probe reads 255 through the
    // REBUILT g_3d_svbg (the O4 viz-witness shape at the new resolution).
    float pprobes[6] = { 0.25f, -0.75f, -6.0f,   1.0f, 0.0f, -3.0f };
    int pshx, pshy, pslx, psly;
    CHECK(screen_pixel(vp, 0.25f, -0.75f, -6.0f, &pshx, &pshy) == 1, "P viz shadow probe on screen");
    CHECK(screen_pixel(vp, 1.0f, 0.0f, -3.0f, &pslx, &psly) == 1, "P viz self probe on screen");
    CHECK(nh3d_shadow_viz_3d(pprobes, 2, vp) == 0, "P viz rc");
    CHECK(nh_composite() == 0, "P viz composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "P viz copy rc");
    printf("[hdcheck] P viz@256 shadowed=%u self=%u\n", (unsigned)PXC(pshx, pshy, 2), (unsigned)PXC(pslx, psly, 2));
    CHECK(PXC(pshx, pshy, 2) == 0, "P binary viz @256 shadow-center reads 0 (rebuilt g_3d_svbg)");
    CHECK(PXC(pslx, psly, 2) == 255, "P binary viz @256 self-probe reads 255 (bias witness)");
    // P5 refusal battery + element-wise no-mutation ---------------------------------------
    static float pra[256 * 256], prb[256 * 256];
    int pn6 = nh3d_shadow_readback_3d(pra, (uint64_t)(256 * 256));
    CHECK(pn6 == 256 * 256, "P refusal snapshot-1 count");
    CHECK(nh3d_shadow_set_resolution_3d(0) == 1, "P res 0 refused");
    CHECK(nh3d_shadow_set_resolution_3d(127) == 1, "P res 127 refused (below floor)");
    CHECK(nh3d_shadow_set_resolution_3d(2049) == 1, "P res 2049 refused (above cap)");
    CHECK(nh3d_shadow_set_resolution_3d(-1) == 1, "P res -1 refused");
    CHECK(nh3d_shadow_set_resolution_3d(2147483647) == 1, "P res INT_MAX refused");
    int pn7 = nh3d_shadow_readback_3d(prb, (uint64_t)(256 * 256));
    CHECK(pn7 == 256 * 256, "P refusal snapshot-2 count");
    int pdiff = 0;
    for (int k = 0; k < 256 * 256; k++) { if (pra[k] != prb[k]) pdiff++; }
    CHECK(pdiff == 0, "P refusals left the shadow map byte-identical (no mutation, no clear)");
    // P6 NPOT sanity 384 (arbitrary-domain claim witness) ----------------------------------
    CHECK(nh3d_shadow_set_resolution_3d(384) == 0, "P set res 384 (NPOT) rc");
    int pn8 = nh3d_shadow_readback_3d(pbig, (uint64_t)(384 * 384));
    CHECK(pn8 == 384 * 384, "P 384 readback count (NPOT extent)");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P 384 render rc");
    int pn9 = nh3d_shadow_readback_3d(pbig, (uint64_t)(384 * 384));
    CHECK(pn9 == 384 * 384, "P 384 post-render readback count");
    int pt384_occ = sh_texel_r(384, 1.0f, 0.0f, -3.0f);
    int pt384_shc = sh_texel_r(384, 0.25f, -0.75f, -6.0f);
    printf("[hdcheck] P 384(NPOT) occ=%.9f want=%.9f (texels %d/%d)\n",
           (double)pbig[pt384_occ], (double)pe256_occ, pt384_occ, pt384_shc);
    CHECK(fabsf(pbig[pt384_occ] - pe256_occ) <= 0.002f, "P 384 occluder depth matches oracle (NPOT)");
    CHECK(pt384_shc == pt384_occ, "P 384 shadow-center texel equals occluder texel (NPOT)");
    CHECK(pbig[pt384_shc] < pe256_recv, "P 384 shadow-center depth below receiver depth (NPOT)");
    // P7 equal-value FULL RESET at 384 (predictable-set semantics) -------------------------
    CHECK(nh3d_shadow_set_resolution_3d(384) == 0, "P equal-value set rc");
    int pn10 = nh3d_shadow_readback_3d(pbig, (uint64_t)(384 * 384));
    CHECK(pn10 == 384 * 384, "P equal-value readback count");
    int peqnon = 0;
    for (int k = 0; k < 384 * 384; k++) { if (pbig[k] != 1.0f) peqnon++; }
    CHECK(peqnon == 0, "P equal-value set cleared the map to all-lit (full-reset semantics)");
    // P8 restore 512 + round-trip byte-identity --------------------------------------------
    CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "P restore res 512 rc");
    CHECK(nh3d_shadow_render_3d(jverts, 16, jidx, 12, jvoff, jvn, jioff, jin, 2, 1) == 0, "P restore render rc");
    int pn11 = nh3d_shadow_readback_3d(pbig, (uint64_t)(512 * 512));
    CHECK(pn11 == 512 * 512, "P restore readback count");
    int prtdiff = 0;
    for (int k = 0; k < 512 * 512; k++) { if (psnap[k] != pbig[k]) prtdiff++; }
    printf("[hdcheck] P round-trip diff=%d (of 262144)\n", prtdiff);
    CHECK(prtdiff == 0, "P restore-to-512 re-render BYTE-IDENTICAL to the P0 snapshot (round-trip fidelity)");
    if (g_fails != 0) { printf("[hdcheck] %d failure(s)\n", g_fails); return 1; }
    printf("[hdcheck] checks green\n");
    return 0;
}
CEOF
cc -O1 -o "$WORK/hd_check" "$WORK/hd_check.c" "$HOST_SRC" packages/niubee.host/render3d_common.c \
   -I"$VENDOR_DIR/include" -L"$VENDOR_DIR/lib" $HOST_LIBS
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/hd_check"
# Post-round-104: the PRE-CREATION resolution witness needs a FRESH process
# (the full run above leaves the shadow core ensured, and the pre-creation
# path only exists before the first ensure): set_resolution BEFORE any
# draw/probe records the resolution, and the first creation builds at it.
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/hd_check" pres

echo "== leg 4: Blood-level end-to-end (hd_ wrapper via throwaway workspace) =="
WS="$WORK/ws"
mkdir -p "$WS/packages" "$WS/hdexp"
# Real-directory copies (symlinks are rejected by the workspace loader);
# APFS clones where available, plain copies otherwise. Exclude the unused
# vendor variants + stale binaries to keep the copy small.
cp -Rc "$REPO/runtime" "$WS/runtime" 2>/dev/null || cp -R "$REPO/runtime" "$WS/runtime"
cp -Rc "$REPO/packages/niubee.host" "$WS/packages/niubee.host" 2>/dev/null || cp -R "$REPO/packages/niubee.host" "$WS/packages/niubee.host"
rm -rf "$WS/packages/niubee.host/vendor-win" "$WS/packages/niubee.host/vendor-android" \
       "$WS/packages/niubee.host/test_host" "$WS/packages/niubee.host/libnh.dylib"
printf 'Workspace { members: ["runtime", "packages/*", "hdexp"] }\n' > "$WS/workspace.blood"
cat > "$WS/hdexp/package.blood" << 'PEOF'
Package {
    name: "hd.check"
    version: "0.1.0"
    deps: [
        Dep { name: "niubee.runtime" }
        Dep { name: "niubee.host", allow_ffi: true }
    ]
}
PEOF
cat > "$WS/hdexp/main.blood" << 'BEOF'
namespace hd.check

// U2 route B (round 96) signed-off host depth lane - Blood-level end-to-end
// leg: drives the NiubeeDepth3d service through the hd_ wrapper
// (host_depth.blood) over the offscreen host, renders a near-red-cube /
// far-blue-cube scene with the near cube drawn FIRST (clear) and the far cube
// SECOND, and asserts element-wise that only a working depth buffer keeps the
// near cube visible at center (without depth testing the far cube would
// overwrite it - the teeth of this check). Expected tile colors are read back
// from the uploaded atlas itself (self-calibrating, no duplicated color
// table). Teeth record (round 96): comparing the center against the FAR tile
// instead made this leg FAIL (exit 1) before reverting.
// ROUND 98 EXTENSION (U2 sampleable-depth sign-off): after the color asserts,
// hd_depth_sampleable / hd_depth_sample run the depth-sampling pass and the
// readback must show the near cube's center-pixel depth STRICTLY SMALLER than
// the far cube's ring-pixel depth (absolute ordering teeth), both strictly
// inside (0,1).

pub fn main() -> u8 {
    provide { niubee.host.NiubeeHost } {
        provide { niubee.host.NiubeeRenderTex } {
            provide { niubee.host.NiubeeRenderLight } {
                provide { niubee.host.NiubeeDepth3d } {
                    run()
                }
            }
        }
    }
}

fn run() -> u8 needs { niubee.host.NiubeeHost, niubee.host.NiubeeRenderTex, niubee.host.NiubeeRenderLight, niubee.host.NiubeeDepth3d } {
    // Wrapper contract (pure, pre-init): documented rc mapping.
    if !niubee.host.hd_rc_ok(niubee.host.HD_RC_OK) { dbg("hdcheck: rc ok broken"); return 1u8 }
    if niubee.host.hd_rc_ok(niubee.host.HD_RC_FAIL) { dbg("hdcheck: rc fail-open broken"); return 1u8 }

    if niubee.host.NiubeeHost.nh_init_offscreen(64, 64) <= 0 {
        dbg("hdcheck: offscreen init failed")
        return 1u8
    }
    let atlas = niubee.runtime.synth_atlas()
    if niubee.host.NiubeeRenderTex.nh_upload_atlas(atlas.view_of(), niubee.runtime.ATLAS_PX, niubee.runtime.ATLAS_PX) <= 0 {
        dbg("hdcheck: atlas upload failed")
        return 1u8
    }
    // Signed-off capability probe through the wrapper (fail closed). Probe
    // runs AFTER init + atlas upload: the depth-tested pipeline binds the
    // atlas, so the probe mirrors nh_draw_mesh's preconditions (before the
    // atlas exists it correctly reports 0/unavailable).
    if !niubee.host.hd_depth_available() {
        dbg("hdcheck: depth lane unavailable on this host")
        return 1u8
    }
    // Pure 3D passthrough through fs_comp: black light target + ambient 1.
    niubee.host.NiubeeRenderLight.nh_set_gi(1.0f32)

    // Scene: near red cube (tile 6) at z=-2, far blue cube (tile 3) at z=-6,
    // plus the ROUND-100 PHASE C occluder: a slate cube (tile 1 - counter-
    // NEUTRAL: neither the red nor the blue whole-frame counter claims it) at
    // (1.3,1.3,-3) half-size 0.3. The convention light casts its shadow onto the far
    // cube's front face (z=-3.5) centered at (1.175,1.175) (displacement
    // dz*(L.x/L.z, L.y/L.z) = -0.5*(0.25,0.25) = (-0.125,-0.125) - EXACT by
    // design); the occluder's screen footprint (px 50..62, py 2..14) touches
    // NO asserted probe above (center (32,32), rings (8,32)/(56,32)) - the
    // Phase-C modulation is verified on dedicated pixels below while every
    // existing assert stays byte-identical.
    let near = niubee.runtime.mesh_cube_tile(niubee.runtime.v3(0.0f32, 0.0f32, -2.0f32), 0.5f32, 6u64)
    let far = niubee.runtime.mesh_cube_tile(niubee.runtime.v3(0.0f32, 0.0f32, -6.0f32), 2.5f32, 3u64)
    let occ = niubee.runtime.mesh_cube_tile(niubee.runtime.v3(1.3f32, 1.3f32, -3.0f32), 0.3f32, 1u64)
    let vv = Vec.new<f32>()
    niubee.runtime.mesh_flatten(near, mut vv)
    niubee.runtime.mesh_flatten(far, mut vv)
    niubee.runtime.mesh_flatten(occ, mut vv)
    let ii = Vec.new<u16>()
    niubee.runtime.mesh_indices_u16(near, mut ii)
    niubee.runtime.mesh_indices_u16(far, mut ii)
    niubee.runtime.mesh_indices_u16(occ, mut ii)
    // Mesh-list descriptors: three 24-vert / 36-idx sub-ranges of the streams.
    let vo = Vec.new<u64>()
    vo.push(0u64)
    vo.push(24u64)
    vo.push(48u64)
    let vn = Vec.new<u64>()
    vn.push(24u64)
    vn.push(24u64)
    vn.push(24u64)
    let io = Vec.new<u64>()
    io.push(0u64)
    io.push(36u64)
    io.push(72u64)
    let inn = Vec.new<u64>()
    inn.push(36u64)
    inn.push(36u64)
    inn.push(36u64)
    let proj = niubee.runtime.mat4_perspective(1.0471976f32, 1.0f32, 0.1f32, 100.0f32)
    let view = niubee.runtime.mat4_look_at(niubee.runtime.v3(0.0f32, 0.0f32, 0.0f32), niubee.runtime.v3(0.0f32, 0.0f32, -1.0f32), niubee.runtime.v3(0.0f32, 1.0f32, 0.0f32))
    let vp = niubee.runtime.mat4_mul(proj, view)
    let vpv = Vec.new<f32>()
    let k = 0u64
    while k < 16u64 {
        vpv.push(vp.m[k])
        k = k + 1u64
    }
    let ld = niubee.runtime.v3_norm(niubee.runtime.v3(0.5f32, 0.8f32, 0.3f32))
    let lv = Vec.new<f32>()
    lv.push(ld.x)
    lv.push(ld.y)
    lv.push(ld.z)

    // ROUND-100 PHASE C: render the shadow map FIRST so the main draw below
    // samples a fresh map (the creation-time clear alone would leave every
    // fragment LIT - factor 1.0 - and the modulation asserts below would see
    // no shadow). Same streams/descriptors as the main draw.
    if !niubee.host.hd_shadow_available() {
        dbg("hdcheck: shadow-map bit missing (phase C pre-render)")
        return 1u8
    }
    if !niubee.host.hd_shadow_render(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1) {
        dbg("hdcheck: phase C pre-draw shadow render refused")
        return 1u8
    }
    // The signed-off batched draw: near FIRST (clear_first=1), far SECOND,
    // occluder THIRD - now shadow-modulated through the main pipeline.
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, vpv.view_of(), lv.view_of(), 1.0f32, 1) {
        dbg("hdcheck: batched depth draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: composite failed")
        return 1u8
    }
    let n = niubee.host.NiubeeHost.nh_pixel_bytes()
    if n != 64u64 * 64u64 * 4u64 {
        dbg("hdcheck: pixel bytes=${n}")
        return 1u8
    }
    let buf = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut buf)

    // Self-calibrated expected colors: tile 6 cell-center and tile 3
    // cell-center straight from the uploaded atlas (RGBA).
    let av = atlas.view_of()
    let near_i = (16u64 * 256u64 + 208u64) * 4u64
    let far_i = (16u64 * 256u64 + 112u64) * 4u64
    let er = av[near_i]
    let eg = av[near_i + 1u64]
    let eb = av[near_i + 2u64]
    let fr = av[far_i]
    let fg = av[far_i + 1u64]
    let fb = av[far_i + 2u64]

    // Element-wise occlusion asserts (BGRA readback: byte0=B, byte1=G, byte2=R).
    let c = (32u64 * 64u64 + 32u64) * 4u64
    let cr = buf[c + 2u64]
    let cg = buf[c + 1u64]
    let cb = buf[c]
    let dcr = if cr > er { cr - er } else { er - cr }
    let dcg = if cg > eg { cg - eg } else { eg - cg }
    let dcb = if cb > eb { cb - eb } else { eb - cb }
    if dcr > 6u8 || dcg > 6u8 || dcb > 6u8 {
        dbg("hdcheck: center pixel not near-tile color (${cr},${cg},${cb}) want (${er},${eg},${eb})")
        return 1u8
    }
    // Ring pixels (outside the near silhouette, inside the far cube): far color.
    let r1 = (32u64 * 64u64 + 8u64) * 4u64
    let r2 = (32u64 * 64u64 + 56u64) * 4u64
    let dr1 = buf[r1 + 2u64]
    let dg1 = buf[r1 + 1u64]
    let db1 = buf[r1]
    let dr2 = buf[r2 + 2u64]
    let dg2 = buf[r2 + 1u64]
    let db2 = buf[r2]
    let e1r = if dr1 > fr { dr1 - fr } else { fr - dr1 }
    let e1g = if dg1 > fg { dg1 - fg } else { fg - dg1 }
    let e1b = if db1 > fb { db1 - fb } else { fb - db1 }
    if e1r > 6u8 || e1g > 6u8 || e1b > 6u8 {
        dbg("hdcheck: ring pixel 1 not far-tile color (${dr1},${dg1},${db1}) want (${fr},${fg},${fb})")
        return 1u8
    }
    let e2r = if dr2 > fr { dr2 - fr } else { fr - dr2 }
    let e2g = if dg2 > fg { dg2 - fg } else { fg - dg2 }
    let e2b = if db2 > fb { db2 - fb } else { fb - db2 }
    if e2r > 6u8 || e2g > 6u8 || e2b > 6u8 {
        dbg("hdcheck: ring pixel 2 not far-tile color (${dr2},${dg2},${db2}) want (${fr},${fg},${fb})")
        return 1u8
    }
    // Whole-frame counters (element-wise scan, never a folded hash): both
    // cubes' contributions must be present - the far cube alone would erase
    // the red count if depth testing failed.
    let red_n = 0u64
    let blue_n = 0u64
    let p = 0u64
    while p < 64u64 * 64u64 {
        let b4 = p * 4u64
        let rr = buf[b4 + 2u64]
        let bb = buf[b4]
        if rr > 150u8 && bb < rr && rr - bb > 100u8 { red_n = red_n + 1u64 }
        if bb > 150u8 && rr < bb && bb - rr > 100u8 { blue_n = blue_n + 1u64 }
        p = p + 1u64
    }
    if red_n < 100u64 || blue_n < 100u64 {
        dbg("hdcheck: occlusion pattern broken red=${red_n} blue=${blue_n}")
        return 1u8
    }
    // ---- ROUND-100 PHASE C: main-pipeline shadow modulation ----
    // The main draw above now samples the shadow map rendered just before it.
    // Dedicated probes (every asserted pixel ABOVE stays byte-identical - the
    // occluder's shadow never touches them, verified by calibration):
    //   shadowed receiver pixel (53,16): far cube's front face inside the
    //     occluder's shadow -> factor 0 -> exact black;
    //   lit receiver pixel (20,55): far cube's front face outside every
    //     shadow -> factor 1 -> the far tile's color (delta <= 6, house
    //     pattern for self-calibrated tile colors);
    //   occluder self pixel (56,7): the occluder's own front face -> factor 1
    //     (the documented 0.002 bias keeps self-comparison LIT) -> the slate
    //     tile's color.
    let ps = (16u64 * 64u64 + 53u64) * 4u64
    let pl = (55u64 * 64u64 + 20u64) * 4u64
    let po = (7u64 * 64u64 + 56u64) * 4u64
    let ssr = buf[ps + 2u64]
    let ssg = buf[ps + 1u64]
    let ssb = buf[ps]
    if ssr != 0u8 || ssg != 0u8 || ssb != 0u8 {
        dbg("hdcheck: phase C shadowed pixel not black (${ssr},${ssg},${ssb})")
        return 1u8
    }
    let lr = buf[pl + 2u64]
    let lg = buf[pl + 1u64]
    let lb = buf[pl]
    let elr = if lr > fr { lr - fr } else { fr - lr }
    let elg = if lg > fg { lg - fg } else { fg - lg }
    let elb = if lb > fb { lb - fb } else { fb - lb }
    if elr > 6u8 || elg > 6u8 || elb > 6u8 {
        dbg("hdcheck: phase C lit pixel off far tile (${lr},${lg},${lb}) want (${fr},${fg},${fb})")
        return 1u8
    }
    // Self-calibrated slate tile (tile 1 cell center) for the occluder probe.
    let occ_i = (16u64 * 256u64 + 48u64) * 4u64
    let ogr = av[occ_i]
    let ogg = av[occ_i + 1u64]
    let ogb = av[occ_i + 2u64]
    let orr = buf[po + 2u64]
    let org = buf[po + 1u64]
    let orb = buf[po]
    let eor = if orr > ogr { orr - ogr } else { ogr - orr }
    let eog = if org > ogg { org - ogg } else { ogg - org }
    let eob = if orb > ogb { orb - ogb } else { ogb - orb }
    if eor > 6u8 || eog > 6u8 || eob > 6u8 {
        dbg("hdcheck: phase C occluder self-pixel off slate tile (${orr},${org},${orb}) want (${ogr},${ogg},${ogb})")
        return 1u8
    }
    // STRICT DARKNESS through the MAIN pipeline (B channel: blue tile).
    if ssb >= lb {
        dbg("hdcheck: phase C darkness ordering broken sh=${ssb} lit=${lb}")
        return 1u8
    }
    // ---- U2 sampleable-depth sign-off leg (round 98) ----
    // The wrapper refuses closed without cap bit1; the sample pass then
    // writes normalized depth as grayscale into the scene target. Re-composite
    // (gi=1 + black light target = passthrough) and read back: the near cube's
    // center-pixel depth must be STRICTLY SMALLER than the far cube's ring-
    // pixel depth (absolute ordering teeth), both strictly inside (0,1).
    if !niubee.host.hd_depth_sampleable() {
        dbg("hdcheck: sampleable bit missing")
        return 1u8
    }
    if !niubee.host.hd_depth_sample() {
        dbg("hdcheck: depth-sample pass refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: composite (depth viz) failed")
        return 1u8
    }
    let buf2 = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut buf2)
    let dn = buf2[c + 2u64]
    let df = buf2[r1 + 2u64]
    dbg("[hdcheck-blood] depth near=${dn} far=${df}")
    if dn >= df {
        dbg("hdcheck: depth ordering broken near=${dn} far=${df}")
        return 1u8
    }
    if dn == 0u8 || dn == 255u8 || df == 0u8 || df == 255u8 {
        dbg("hdcheck: depth bounds broken near=${dn} far=${df}")
        return 1u8
    }
    // ---- U2 depth-readback sign-off leg (round 99) ----
    // The wrapper refuses closed without cap bit2; the readback hands back
    // EXACT f32 depths (no 8-bit quantization). Assert: count form, ordering
    // near<far (cube scene - see note below), every sample within [0,1],
    // values matching the scene projection, and the PRECISION WITNESS
    // against the 8-bit round-trip byte dn from the sample pass above (the
    // f32 must differ from dn/255 by more than float noise - a quantized
    // value could not). Count-form rc: positive = samples written, 0 =
    // closed.
    if !niubee.host.hd_depth_readback_available() {
        dbg("hdcheck: readback bit missing")
        return 1u8
    }
    let dr = Vec.filled<f32>(4096u64, 0.0f32)
    let nr = niubee.host.hd_depth_readback(mut dr, 4096u64)
    if nr != 4096 {
        dbg("hdcheck: readback count broken nr=${nr}")
        return 1u8
    }
    // Refusal form: max_samples=0 refuses closed BEFORE FFI (rc 0).
    let r0 = niubee.host.hd_depth_readback(mut dr, 0u64)
    if r0 != 0 {
        dbg("hdcheck: max_samples=0 not refused r0=${r0}")
        return 1u8
    }
    let rn = dr[32u64 * 64u64 + 32u64]
    let rf = dr[32u64 * 64u64 + 50u64]
    dbg("[hdcheck-blood] readback near=${rn} far=${rf}")
    // (a) ORDERING + (c) BOUNDS (element-wise scan, never a folded hash).
    // NOTE: this leg's scene is CUBES, not the C harness's quads - the far
    // cube's front face (half-size 2.5 at distance 3.5) covers the WHOLE
    // viewport, so there is no cleared-background pixel here (the
    // background-exactly-1.0 check lives in the C harness leg, whose far
    // quad leaves (2,2) uncovered). Ordering is therefore near < far only.
    if rn >= rf {
        dbg("hdcheck: readback ordering broken near=${rn} far=${rf}")
        return 1u8
    }
    let oob_n = 0u64
    let q = 0u64
    while q < 4096u64 {
        if dr[q] < 0.0f32 || dr[q] > 1.0f32 { oob_n = oob_n + 1u64 }
        q = q + 1u64
    }
    if oob_n != 0u64 {
        dbg("hdcheck: readback out-of-bounds samples=${oob_n}")
        return 1u8
    }
    // Expected NDC-z from the scene projection (view = identity): the
    // probes hit the cubes' CAMERA-FACING faces - near cube center z=-2
    // half-size 0.5 -> front face z=-1.5; far cube center z=-6 half-size
    // 2.5 -> front face z=-3.5. clip_z = m10*(-zc) + m14, w = -zc,
    // NDC-z = clip_z/w.
    let m10 = (100.0f32 + 0.1f32) / (0.1f32 - 100.0f32)
    let m14 = (2.0f32 * 100.0f32 * 0.1f32) / (0.1f32 - 100.0f32)
    let en = (m10 * -1.5f32 + m14) / 1.5f32
    let ef = (m10 * -3.5f32 + m14) / 3.5f32
    let den = if rn > en { rn - en } else { en - rn }
    let def = if rf > ef { rf - ef } else { ef - rf }
    if den > 0.0002f32 || def > 0.0002f32 {
        dbg("hdcheck: readback off projection near=${rn} want=${en} far=${rf} want=${ef}")
        return 1u8
    }
    // (b) FULL-PRECISION WITNESS: the f32 readback differs from the 8-bit
    // round-trip value (dn/255, dn from the grayscale sample pass above) by
    // more than float noise - impossible for a quantized value.
    let qn = dn.to_f32() / 255.0f32
    let dqn = if rn > qn { rn - qn } else { qn - rn }
    dbg("[hdcheck-blood] witness |f32-8bit|=${dqn} (8bit=${qn})")
    if dqn <= 0.000001f32 {
        dbg("hdcheck: precision witness broken (readback looks quantized) dqn=${dqn}")
        return 1u8
    }
    // ---- U2 GPU shadow map sign-off leg (round 100) ----
    // The wrapper refuses closed without cap bit3; hd_shadow_render draws the
    // SAME cube scene from the documented light POV (C-fixed convention in
    // render3d_common.h: L = normalize(0.25,0.25,1) toward the light, eye
    // L*24 -> origin, up +Y, ortho half 8 / near 8 / far 40) into the
    // independent 512x512 target, and hd_shadow_readback hands back exact
    // f32 light-space depths. Calibration (independent closed-form oracle
    // below; the C core builds the same mapping through a matrix product):
    // the near cube (center (0,0,-2), half 0.5) shadows the far cube's front
    // face (z=-3.5) centered at (-0.5,-0.5,-3.5) - displacement
    // dz*(L.x/L.z, L.y/L.z) with dz=-2 gives (-0.5,-0.5), EXACT by design;
    // its shadow ray passes through the near cube's front-face center
    // (0,0,-1.5), so the occluder probe and the shadow-center probe share
    // one texel (structural identity assert). (1.5,0,-3.5) on the far front
    // face is LIT (outside the occluder's light-space silhouette); (6,6,-6)
    // is cleared background (inside the ortho volume, outside both cubes).
    if !niubee.host.hd_shadow_available() {
        dbg("hdcheck: shadow-map bit missing")
        return 1u8
    }
    if !niubee.host.hd_shadow_render(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1) {
        dbg("hdcheck: shadow render refused")
        return 1u8
    }
    let sres = niubee.host.HD_SHADOW_RES * niubee.host.HD_SHADOW_RES
    let sdr = Vec.filled<f32>(sres, 0.0f32)
    let snr = niubee.host.hd_shadow_readback(mut sdr, sres)
    if snr != sres.to_i32() {
        dbg("hdcheck: shadow readback count broken snr=${snr}")
        return 1u8
    }
    // Refusal form: max_samples=0 refuses closed BEFORE FFI (rc 0).
    let sr0 = niubee.host.hd_shadow_readback(mut sdr, 0u64)
    if sr0 != 0 {
        dbg("hdcheck: shadow max_samples=0 not refused sr0=${sr0}")
        return 1u8
    }
    // Independent light-convention oracle (closed form; mirrors the
    // documented convention in the host package's render3d_common.h).
    let sl = niubee.runtime.v3_norm(niubee.runtime.v3(0.25f32, 0.25f32, 1.0f32))
    let se = niubee.runtime.v3_scale(sl, 24.0f32)
    let sf = niubee.runtime.v3_scale(sl, -1.0f32)
    let ss = niubee.runtime.v3_norm(niubee.runtime.v3_cross(sf, niubee.runtime.v3(0.0f32, 1.0f32, 0.0f32)))
    let su = niubee.runtime.v3_cross(ss, sf)
    let t_occ = sh_texel(sl, se, ss, su, niubee.runtime.v3(0.0f32, 0.0f32, -1.5f32))
    let t_shc = sh_texel(sl, se, ss, su, niubee.runtime.v3(-0.5f32, -0.5f32, -3.5f32))
    let t_lit = sh_texel(sl, se, ss, su, niubee.runtime.v3(1.5f32, 0.0f32, -3.5f32))
    let t_bg = sh_texel(sl, se, ss, su, niubee.runtime.v3(6.0f32, 6.0f32, -6.0f32))
    let e_occ = sh_depth(sl, niubee.runtime.v3(0.0f32, 0.0f32, -1.5f32))
    let e_recv = sh_depth(sl, niubee.runtime.v3(-0.5f32, -0.5f32, -3.5f32))
    let e_lit = sh_depth(sl, niubee.runtime.v3(1.5f32, 0.0f32, -3.5f32))
    let r_occ = sdr[t_occ]
    let r_shc = sdr[t_shc]
    let r_lit = sdr[t_lit]
    let r_bg = sdr[t_bg]
    dbg("[hdcheck-blood] shadow occ=${r_occ} recv=${r_shc} want_recv_own=${e_recv} lit=${r_lit} bg=${r_bg}")
    // Structural identity: the shadow-center probe lies on the SAME light
    // ray as the occluder front-face center, so both land on one texel.
    if t_shc != t_occ {
        dbg("hdcheck: shadow texel identity broken t_shc=${t_shc} t_occ=${t_occ}")
        return 1u8
    }
    // Occluder texel matches its expected light depth (tolerance 0.002:
    // half-texel sampling bound plus float noise - see the C leg's note).
    let docc = if r_occ > e_occ { r_occ - e_occ } else { e_occ - r_occ }
    if docc > 0.002f32 {
        dbg("hdcheck: occluder shadow depth off oracle r=${r_occ} want=${e_occ}")
        return 1u8
    }
    // THE SHADOW ASSERT: the shadow-center texel records the OCCLUDER's
    // depth - strictly below the receiver's own depth there (occluder closer
    // to the light than the receiver surface where it casts its shadow).
    if r_shc >= e_recv {
        dbg("hdcheck: shadow ordering broken r_shc=${r_shc} recv_own=${e_recv}")
        return 1u8
    }
    if r_shc <= 0.0f32 || r_shc >= 1.0f32 {
        dbg("hdcheck: shadow bounds broken r_shc=${r_shc}")
        return 1u8
    }
    // Lit receiver texel matches its expected depth; cross-texel ordering
    // holds: occluder depth strictly below lit-receiver depth.
    let dlit = if r_lit > e_lit { r_lit - e_lit } else { e_lit - r_lit }
    if dlit > 0.002f32 {
        dbg("hdcheck: lit receiver shadow depth off oracle r=${r_lit} want=${e_lit}")
        return 1u8
    }
    if r_occ >= r_lit {
        dbg("hdcheck: cross-texel ordering broken r_occ=${r_occ} r_lit=${r_lit}")
        return 1u8
    }
    // Cleared background reads exactly 1.0.
    if r_bg != 1.0f32 {
        dbg("hdcheck: shadow background not 1.0 r_bg=${r_bg}")
        return 1u8
    }
    // ---- U2 GPU shadow map Phase B viz leg (round 100) ----
    // hd_shadow_viz renders one screen-space quad per WORLD-space probe at
    // the probe's main-view position; each fragment compares against the
    // shadow map (textureSampleCompare, Less + documented 0.002 light-ward
    // bias) and writes the factor as grayscale. Cube-scene probes + expected
    // pixels (calibrated from the scene projection): V1 (-0.5,-0.5,-3.5)
    // shadow center on the far cube's front face -> pixel (24,39), factor 0;
    // V2 (1.5,0,-3.5) lit point -> pixel (55,32), factor 255; V3 (0,0,-1.5)
    // the NEAR CUBE's own front-face center -> pixel (32,32), factor 255 -
    // THE BIAS WITNESS (a surface comparing against its own recorded depth
    // reads LIT with the bias). gi=1 + black light target already established
    // (the clear_first=1 draw above), so composite is a pure passthrough;
    // bytes are EXACT (binary factor: 255 lit / 0 shadowed).
    let pv = Vec.new<f32>()
    pv.push(-0.5f32)
    pv.push(-0.5f32)
    pv.push(-3.5f32)
    pv.push(1.5f32)
    pv.push(0.0f32)
    pv.push(-3.5f32)
    pv.push(0.0f32)
    pv.push(0.0f32)
    pv.push(-1.5f32)
    if !niubee.host.hd_shadow_viz(pv.view_of(), 3u64, vpv.view_of()) {
        dbg("hdcheck: shadow viz refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: composite (shadow viz) failed")
        return 1u8
    }
    let buf3 = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut buf3)
    let w1 = (39u64 * 64u64 + 24u64) * 4u64
    let w2 = (32u64 * 64u64 + 55u64) * 4u64
    let w3 = (32u64 * 64u64 + 32u64) * 4u64
    let f_sh = buf3[w1 + 2u64]
    let f_lit = buf3[w2 + 2u64]
    let f_self = buf3[w3 + 2u64]
    dbg("[hdcheck-blood] shadowviz shadowed=${f_sh} lit=${f_lit} self=${f_self}")
    if f_sh != 0u8 || buf3[w1 + 1u64] != 0u8 || buf3[w1] != 0u8 {
        dbg("hdcheck: shadowed probe not 0 (${f_sh})")
        return 1u8
    }
    if f_lit != 255u8 || buf3[w2 + 1u64] != 255u8 || buf3[w2] != 255u8 {
        dbg("hdcheck: lit probe not 255 (${f_lit})")
        return 1u8
    }
    if f_self != 255u8 || buf3[w3 + 1u64] != 255u8 || buf3[w3] != 255u8 {
        dbg("hdcheck: bias witness broken (self-probe not 255: ${f_self})")
        return 1u8
    }
    // STRICT DARKNESS: the shadowed probe is strictly darker than the lit one.
    if f_sh >= f_lit {
        dbg("hdcheck: shadow darkness ordering broken sh=${f_sh} lit=${f_lit}")
        return 1u8
    }
    // ---- POST-R100: shadow light/volume configurability ----
    // Runs AFTER every pre-existing assert above (neutrality by construction:
    // nothing here touches a pixel or state the earlier legs asserted on).
    // The map currently holds the cube scene under the DEFAULT light.
    // (1) Refusal forms: a short array (shape gate BEFORE FFI) and a
    // zero-length direction (C-side numeric gate -> rc 1 -> false); an
    // ELEMENT-WISE two-snapshot compare proves the refusals mutate NOTHING
    // (byte-identical full 512x512 map - no state change, not even the
    // invalidation clear).
    let sres2 = niubee.host.HD_SHADOW_RES * niubee.host.HD_SHADOW_RES
    let sa = Vec.filled<f32>(sres2, 0.0f32)
    let na = niubee.host.hd_shadow_readback(mut sa, sres2)
    if na != sres2.to_i32() {
        dbg("hdcheck: configurability snapshot readback broken na=${na}")
        return 1u8
    }
    let short_d = Vec.new<f32>()
    short_d.push(1.0f32)
    short_d.push(0.0f32)
    if niubee.host.hd_shadow_set_light(short_d.view_of()) {
        dbg("hdcheck: short dir not refused")
        return 1u8
    }
    let zero_d = Vec.new<f32>()
    zero_d.push(0.0f32)
    zero_d.push(0.0f32)
    zero_d.push(0.0f32)
    if niubee.host.hd_shadow_set_light(zero_d.view_of()) {
        dbg("hdcheck: zero-length dir not refused")
        return 1u8
    }
    let sb = Vec.filled<f32>(sres2, 0.0f32)
    let nb = niubee.host.hd_shadow_readback(mut sb, sres2)
    if nb != sres2.to_i32() {
        dbg("hdcheck: configurability snapshot-2 readback broken nb=${nb}")
        return 1u8
    }
    let kdiff = 0u64
    let ki = 0u64
    while ki < sres2 {
        if sa[ki] != sb[ki] { kdiff = kdiff + 1u64 }
        ki = ki + 1u64
    }
    if kdiff != 0u64 {
        dbg("hdcheck: refusals mutated the shadow map (kdiff=${kdiff})")
        return 1u8
    }
    // The pre-set map must be non-trivial (otherwise the invalidation witness
    // below would be vacuous) - the R100 cube scene recorded shadows.
    let knon = 0u64
    let kj = 0u64
    while kj < sres2 {
        if sa[kj] != 1.0f32 { knon = knon + 1u64 }
        kj = kj + 1u64
    }
    if knon == 0u64 {
        dbg("hdcheck: pre-set shadow map trivial (invalidation witness vacuous)")
        return 1u8
    }
    // (2) Configure the NEW rational-tilt light (raw form; C normalizes) and
    // prove the INVALIDATION POLICY: the live map clears to all-lit.
    let nl = Vec.new<f32>()
    nl.push(1.0f32)
    nl.push(0.0f32)
    nl.push(1.0f32)
    if !niubee.host.hd_shadow_set_light(nl.view_of()) {
        dbg("hdcheck: set new light refused")
        return 1u8
    }
    let sc = Vec.filled<f32>(sres2, 0.0f32)
    let nc = niubee.host.hd_shadow_readback(mut sc, sres2)
    if nc != sres2.to_i32() {
        dbg("hdcheck: post-set readback broken nc=${nc}")
        return 1u8
    }
    let knon2 = 0u64
    let kk = 0u64
    while kk < sres2 {
        if sc[kk] != 1.0f32 { knon2 = knon2 + 1u64 }
        kk = kk + 1u64
    }
    if knon2 != 0u64 {
        dbg("hdcheck: light change did not clear the map (knon2=${knon2})")
        return 1u8
    }
    // (3) Render the cube scene under the NEW light and pin the closed-form
    // oracle for the new direction (the parameterized helpers at the bottom):
    // L2 = normalize(1,0,1) displaces shadows by dz*(L.x/L.z, L.y/L.z) =
    // dz*(1,0) - the near cube's front-face center (0,0,-1.5) shadows the far
    // cube's front face (z=-3.5) at (-2,0,-3.5) (dz=-2, EXACT by design); lit
    // point (0,2,-3.5) - chosen with STRICTLY GREATER view distance than the
    // occluder probe (24 + 0.7071*(3.5-0) > 24 + 0.7071*1.5, so the
    // cross-texel ordering assert is non-degenerate under L2; (2,0,-3.5)
    // would tie exactly) and outside the occluder's shadow (the cube's
    // light-space silhouette projects to the face band x in [-2.5,-0.5],
    // y in [-0.5,0.5]); background (0,6,-6) (inside the volume, outside
    // both cubes).
    if !niubee.host.hd_shadow_render(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1) {
        dbg("hdcheck: new-light shadow render refused")
        return 1u8
    }
    let sd = Vec.filled<f32>(sres2, 0.0f32)
    let nsd = niubee.host.hd_shadow_readback(mut sd, sres2)
    if nsd != sres2.to_i32() {
        dbg("hdcheck: new-light readback broken nsd=${nsd}")
        return 1u8
    }
    let sl2 = niubee.runtime.v3_norm(niubee.runtime.v3(1.0f32, 0.0f32, 1.0f32))
    let se2 = niubee.runtime.v3_scale(sl2, 24.0f32)
    let sf2 = niubee.runtime.v3_scale(sl2, -1.0f32)
    let ss2 = niubee.runtime.v3_norm(niubee.runtime.v3_cross(sf2, niubee.runtime.v3(0.0f32, 1.0f32, 0.0f32)))
    let su2 = niubee.runtime.v3_cross(ss2, sf2)
    let t_occ2 = sh_texel(sl2, se2, ss2, su2, niubee.runtime.v3(0.0f32, 0.0f32, -1.5f32))
    let t_shc2 = sh_texel(sl2, se2, ss2, su2, niubee.runtime.v3(-2.0f32, 0.0f32, -3.5f32))
    let t_lit2 = sh_texel(sl2, se2, ss2, su2, niubee.runtime.v3(0.0f32, 2.0f32, -3.5f32))
    let t_bg2 = sh_texel(sl2, se2, ss2, su2, niubee.runtime.v3(0.0f32, 6.0f32, -6.0f32))
    let e_occ2 = sh_depth(sl2, niubee.runtime.v3(0.0f32, 0.0f32, -1.5f32))
    let e_recv2 = sh_depth(sl2, niubee.runtime.v3(-2.0f32, 0.0f32, -3.5f32))
    let e_lit2 = sh_depth(sl2, niubee.runtime.v3(0.0f32, 2.0f32, -3.5f32))
    let r_occ2 = sd[t_occ2]
    let r_shc2 = sd[t_shc2]
    let r_lit2 = sd[t_lit2]
    let r_bg2 = sd[t_bg2]
    dbg("[hdcheck-blood] newlight occ=${r_occ2} want=${e_occ2} recv=${r_shc2} want_recv_own=${e_recv2} lit=${r_lit2} bg=${r_bg2}")
    // Structural identity: the shadow-center probe shares the occluder's
    // light ray under the new direction too.
    if t_shc2 != t_occ2 {
        dbg("hdcheck: new-light texel identity broken t_shc=${t_shc2} t_occ=${t_occ2}")
        return 1u8
    }
    let docc2 = if r_occ2 > e_occ2 { r_occ2 - e_occ2 } else { e_occ2 - r_occ2 }
    if docc2 > 0.002f32 {
        dbg("hdcheck: new-light occluder depth off oracle r=${r_occ2} want=${e_occ2}")
        return 1u8
    }
    if r_shc2 >= e_recv2 {
        dbg("hdcheck: new-light shadow ordering broken r_shc=${r_shc2} recv_own=${e_recv2}")
        return 1u8
    }
    if r_shc2 <= 0.0f32 || r_shc2 >= 1.0f32 {
        dbg("hdcheck: new-light shadow bounds broken r_shc=${r_shc2}")
        return 1u8
    }
    let dlit2 = if r_lit2 > e_lit2 { r_lit2 - e_lit2 } else { e_lit2 - r_lit2 }
    if dlit2 > 0.002f32 {
        dbg("hdcheck: new-light lit depth off oracle r=${r_lit2} want=${e_lit2}")
        return 1u8
    }
    if r_occ2 >= r_lit2 {
        dbg("hdcheck: new-light cross-texel ordering broken r_occ=${r_occ2} r_lit=${r_lit2}")
        return 1u8
    }
    if r_bg2 != 1.0f32 {
        dbg("hdcheck: new-light background not 1.0 r_bg=${r_bg2}")
        return 1u8
    }
    // (4) Volume configurability through the wrapper: the local domain gates
    // refuse closed BEFORE FFI; a successful set invalidates (the map from
    // (3) is non-trivial, so the all-lit witness below is meaningful).
    if niubee.host.hd_shadow_set_volume(0.0f32, 8.0f32, 40.0f32) {
        dbg("hdcheck: half=0 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_volume(8.0f32, 40.0f32, 8.0f32) {
        dbg("hdcheck: far<=near not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_volume(8.0f32, -1.0f32, 40.0f32) {
        dbg("hdcheck: near<0 not refused")
        return 1u8
    }
    if !niubee.host.hd_shadow_set_volume(12.0f32, 8.0f32, 60.0f32) {
        dbg("hdcheck: enlarged volume refused")
        return 1u8
    }
    let sv = Vec.filled<f32>(sres2, 0.0f32)
    let nsv = niubee.host.hd_shadow_readback(mut sv, sres2)
    if nsv != sres2.to_i32() {
        dbg("hdcheck: post-volume readback broken nsv=${nsv}")
        return 1u8
    }
    let lnon = 0u64
    let kl = 0u64
    while kl < sres2 {
        if sv[kl] != 1.0f32 { lnon = lnon + 1u64 }
        kl = kl + 1u64
    }
    if lnon != 0u64 {
        dbg("hdcheck: volume change did not clear the map (lnon=${lnon})")
        return 1u8
    }
    // (5) Restore the round-100 defaults through the documented default
    // constants (proves the restore path + that the constants mirror the C
    // default exactly).
    let dl = Vec.new<f32>()
    dl.push(niubee.host.HD_SHADOW_LIGHT_DEF_X)
    dl.push(niubee.host.HD_SHADOW_LIGHT_DEF_Y)
    dl.push(niubee.host.HD_SHADOW_LIGHT_DEF_Z)
    if !niubee.host.hd_shadow_set_light(dl.view_of()) {
        dbg("hdcheck: default light restore refused")
        return 1u8
    }
    if !niubee.host.hd_shadow_set_volume(niubee.host.HD_SHADOW_ORTHO_HALF_DEF, niubee.host.HD_SHADOW_NEAR_DEF, niubee.host.HD_SHADOW_FAR_DEF) {
        dbg("hdcheck: default volume restore refused")
        return 1u8
    }
    // ---- ROUND-102: core-mediated depth-consuming post-FX - depth fog ----
    // Runs AFTER every pre-existing assert above (neutrality by construction).
    // The wrapper refuses closed without cap bit1 (the fog pass samples the
    // scene depth texture - NO new cap bit, round-101 precedent: no new
    // resource/usage shape). Flow: re-draw the cube scene fresh (clear_first=1;
    // the shadow map is all-lit after the configurability restores above, so
    // ambient 1.0 gives a clean albedo passthrough), snapshot the pre-fog frame,
    // read back the EXACT depths (R99 lane), apply GREEN fog with ramp [2,4] in
    // view distance (density 1 = CPU-lane parity), then assert:
    //   (a1) the near cube's front-face pixel (view distance 1.5 < ramp start 2
    //        -> factor 0) stays within a tight tolerance of its pre-fog bytes;
    //   (a2) the far cube's front-face pixel (distance 3.5 -> factor 0.75)
    //        shifts toward the fog color by the CLOSED-FORM amount - the exact
    //        readback depth fed into the linearization+ramp formulas
    //        (fog_lin/fog_clamp01 helpers at the bottom);
    //   (a3) the L1 shift ordering near <= far holds (two-point monotonicity
    //        mirror - the multi-distance gradient monotonicity lives in the C
    //        harness leg, whose scene has three distinct probe depths);
    //   (b)  the local refuse-before-FFI gates (negative density / near>=far /
    //        short fog_rgb) all refuse closed. NaN refusal coverage lives in the
    //        C harness leg (the authoritative numeric validation is C-side).
    if !niubee.host.hd_depth_sampleable() {
        dbg("hdcheck: sampleable bit missing (fog precondition)")
        return 1u8
    }
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, vpv.view_of(), lv.view_of(), 1.0f32, 1) {
        dbg("hdcheck: fog scene re-draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: fog pre-composite failed")
        return 1u8
    }
    let bufp = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bufp)
    let drf = Vec.filled<f32>(4096u64, 0.0f32)
    let nrf = niubee.host.hd_depth_readback(mut drf, 4096u64)
    if nrf != 4096 {
        dbg("hdcheck: fog depth readback broken nrf=${nrf}")
        return 1u8
    }
    // Exact depths at the two probes: near cube front face z=-1.5 (view
    // distance 1.5), far cube front face z=-3.5 (view distance 3.5) - the R99
    // leg's probe pixels (center (32,32) / ring (8,32)).
    let rn2 = drf[32u64 * 64u64 + 32u64]
    let rf2 = drf[32u64 * 64u64 + 8u64]
    let dn2 = fog_lin(rn2, 0.1f32, 100.0f32)
    let df2 = fog_lin(rf2, 0.1f32, 100.0f32)
    let fn2 = fog_clamp01((dn2 - 2.0f32) / 2.0f32)
    let ff2 = fog_clamp01((df2 - 2.0f32) / 2.0f32)
    dbg("[hdcheck-blood] fog near d=${dn2} f=${fn2} far d=${df2} f=${ff2}")
    // Apply the fog through the wrapper (green, ramp [2,4], density 1).
    let fgv = Vec.new<f32>()
    fgv.push(0.0f32)
    fgv.push(1.0f32)
    fgv.push(0.0f32)
    if !niubee.host.hd_postfx_depth_fog(1.0f32, 2.0f32, 4.0f32, 0.1f32, 100.0f32, fgv.view_of()) {
        dbg("hdcheck: fog pass refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: fog post-composite failed")
        return 1u8
    }
    let bufo = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bufo)
    // (a1) NEAR pixel: factor 0 -> within tolerance 1 of the pre-fog bytes on
    // all four channels (the blend identity; the tolerance absorbs any backend
    // rounding noise - the C leg pins this BYTE-EXACT).
    let cn = (32u64 * 64u64 + 32u64) * 4u64
    let ndiff = 0u64
    let cc = 0u64
    while cc < 4u64 {
        let dv = if bufo[cn + cc] > bufp[cn + cc] { bufo[cn + cc] - bufp[cn + cc] } else { bufp[cn + cc] - bufo[cn + cc] }
        if dv > 1u8 { ndiff = ndiff + 1u64 }
        cc = cc + 1u64
    }
    if ndiff != 0u64 {
        dbg("hdcheck: fog near pixel not unchanged (ndiff=${ndiff})")
        return 1u8
    }
    // (a2) FAR pixel: closed-form shift toward the fog color, computed from the
    // snapshot's OWN pre-fog bytes (self-calibrated) and the exact-depth factor.
    // Float expectations compared with tolerance 1.0 (the hardware stores
    // round-to-nearest; |round(x) - x| <= 0.5). BGRA: byte0=B(fog 0), byte1=G
    // (fog 1), byte2=R(fog 0).
    let cf = (32u64 * 64u64 + 8u64) * 4u64
    let efb = bufp[cf].to_f32() * (1.0f32 - ff2)
    let efg = 255.0f32 * ff2 + bufp[cf + 1u64].to_f32() * (1.0f32 - ff2)
    let efr = bufp[cf + 2u64].to_f32() * (1.0f32 - ff2)
    let dfb = if bufo[cf].to_f32() > efb { bufo[cf].to_f32() - efb } else { efb - bufo[cf].to_f32() }
    let dfg = if bufo[cf + 1u64].to_f32() > efg { bufo[cf + 1u64].to_f32() - efg } else { efg - bufo[cf + 1u64].to_f32() }
    let dfr = if bufo[cf + 2u64].to_f32() > efr { bufo[cf + 2u64].to_f32() - efr } else { efr - bufo[cf + 2u64].to_f32() }
    if dfb > 1.0f32 || dfg > 1.0f32 || dfr > 1.0f32 {
        dbg("hdcheck: fog far pixel off closed-form blend (dfb=${dfb} dfg=${dfg} dfr=${dfr})")
        return 1u8
    }
    // (a3) Two-point monotonicity mirror: the L1 shift at the near pixel
    // (factor 0 -> zero shift) must be <= the shift at the far pixel.
    let shn = 0u64
    let shf = 0u64
    let sc = 0u64
    while sc < 3u64 {
        let dvn = if bufo[cn + sc] > bufp[cn + sc] { bufo[cn + sc] - bufp[cn + sc] } else { bufp[cn + sc] - bufo[cn + sc] }
        let dvf = if bufo[cf + sc] > bufp[cf + sc] { bufo[cf + sc] - bufp[cf + sc] } else { bufp[cf + sc] - bufo[cf + sc] }
        shn = shn + dvn.to_u64()
        shf = shf + dvf.to_u64()
        sc = sc + 1u64
    }
    dbg("[hdcheck-blood] fog shift near=${shn} far=${shf}")
    if shn > shf {
        dbg("hdcheck: fog monotonicity broken shn=${shn} shf=${shf}")
        return 1u8
    }
    // (b) Refuse-before-FFI gates (local; the authoritative numeric validation
    // is C-side - exercised in the C harness leg incl. NaN forms).
    if niubee.host.hd_postfx_depth_fog(-1.0f32, 2.0f32, 4.0f32, 0.1f32, 100.0f32, fgv.view_of()) {
        dbg("hdcheck: fog negative density not refused")
        return 1u8
    }
    if niubee.host.hd_postfx_depth_fog(1.0f32, 4.0f32, 2.0f32, 0.1f32, 100.0f32, fgv.view_of()) {
        dbg("hdcheck: fog near>=far not refused")
        return 1u8
    }
    let fgs = Vec.new<f32>()
    fgs.push(0.0f32)
    fgs.push(1.0f32)
    if niubee.host.hd_postfx_depth_fog(1.0f32, 2.0f32, 4.0f32, 0.1f32, 100.0f32, fgs.view_of()) {
        dbg("hdcheck: fog short array not refused")
        return 1u8
    }
    // ---- ROUND-103: PCF soft shadows through the hd_ wrappers ----
    // Runs AFTER every pre-existing assert above (neutrality by construction).
    // The wrappers refuse closed without cap bit3 (PCF samples the shadow
    // texture through the SAME Less comparison sampler - NO new cap bit,
    // round-101/102 precedent). Flow:
    //   (1) local refuse-before-FFI gates (the authoritative numeric validation
    //       is C-side - exercised in the C harness leg incl. NaN forms);
    //   (2) re-render the cube scene's shadow map fresh (the configurability
    //       block left it all-lit after the default-volume restore) and read
    //       back the EXACT depths (R100 lane);
    //   (3) a Blood-side oracle scan (pcf_expect below) finds the first
    //       strictly-intermediate penumbra probe along (x, -0.5, -3.5) - the
    //       near cube's shadow boundary on the far cube's front face is at
    //       x=0.25 by the rational displacement design;
    //   (4) hd_shadow_viz_pcf measures deep-shadow / deep-lit / penumbra
    //       probes: EXACT convergence bytes (0 / 255), a strictly-intermediate
    //       penumbra byte matching the oracle (+-1 UNORM rounding), and the
    //       two-point monotonicity mirror (lit > pen > shadowed - direction
    //       documented; the multi-point gradient lives in the C harness leg);
    //   (5) main-pipeline opt-in via hd_shadow_set_pcf: the deep-extreme
    //       pixels stay IDENTICAL between the binary and PCF frames
    //       (convergence), the frame DIFFERS somewhere (soft edges exist in
    //       the cube scene), and the knob-off redraw is BYTE-IDENTICAL to the
    //       binary baseline (neutrality witness).
    // (1) Local refuse-before-FFI gates.
    if niubee.host.hd_shadow_set_pcf(2, 1.0f32) {
        dbg("hdcheck: pcf enabled=2 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_pcf(-1, 1.0f32) {
        dbg("hdcheck: pcf enabled=-1 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_pcf(1, -0.5f32) {
        dbg("hdcheck: pcf negative radius not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_pcf(1, 2.5f32) {
        dbg("hdcheck: pcf radius>2 not refused")
        return 1u8
    }
    let pfs = Vec.new<f32>()
    pfs.push(0.0f32)
    if niubee.host.hd_shadow_viz_pcf(pfs.view_of(), 1u64, vpv.view_of(), 1.0f32) {
        dbg("hdcheck: pcf viz short probes not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_viz_pcf(vv.view_of(), 0u64, vpv.view_of(), 1.0f32) {
        dbg("hdcheck: pcf viz nprobes=0 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_viz_pcf(vv.view_of(), 1u64, vpv.view_of(), -0.5f32) {
        dbg("hdcheck: pcf viz negative radius not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_viz_pcf(vv.view_of(), 1u64, vpv.view_of(), 2.5f32) {
        dbg("hdcheck: pcf viz radius>2 not refused")
        return 1u8
    }
    // (2) Fresh shadow render + exact readback.
    if !niubee.host.hd_shadow_available() {
        dbg("hdcheck: pcf shadow bit missing")
        return 1u8
    }
    if !niubee.host.hd_shadow_render(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1) {
        dbg("hdcheck: pcf shadow render refused")
        return 1u8
    }
    let sres3 = niubee.host.HD_SHADOW_RES * niubee.host.HD_SHADOW_RES
    let ndr3 = Vec.filled<f32>(sres3, 0.0f32)
    let nnr3 = niubee.host.hd_shadow_readback(mut ndr3, sres3)
    if nnr3 != sres3.to_i32() {
        dbg("hdcheck: pcf shadow readback broken nnr3=${nnr3}")
        return 1u8
    }
    // (3) Oracle scan for the penumbra probe (basis mirrors the R100 oracle).
    let nsl = niubee.runtime.v3_norm(niubee.runtime.v3(0.25f32, 0.25f32, 1.0f32))
    let nse = niubee.runtime.v3_scale(nsl, 24.0f32)
    let nsf = niubee.runtime.v3_scale(nsl, -1.0f32)
    let nss = niubee.runtime.v3_norm(niubee.runtime.v3_cross(nsf, niubee.runtime.v3(0.0f32, 1.0f32, 0.0f32)))
    let nsu = niubee.runtime.v3_cross(nss, nsf)
    let npenx = 0.0f32
    let npenf = 0.0f32
    let npen_ok = 0u64
    let nrx = 0.10f32
    while nrx <= 0.45f32 && npen_ok == 0u64 {
        let np = niubee.runtime.v3(nrx, -0.5f32, -3.5f32)
        let ndv = niubee.runtime.v3_sub(np, nse)
        let nvx = niubee.runtime.v3_dot(ndv, nss)
        let nvy = niubee.runtime.v3_dot(ndv, nsu)
        let nu = (nvx / 8.0f32) * 0.5f32 + 0.5f32
        let nv = 0.5f32 - (nvy / 8.0f32) * 0.5f32
        let nrz = sh_depth(nsl, np)
        // Texel-boundary margin (same convention as the C leg: uv*512 away
        // from integer boundaries so oracle and GPU nearest sampling agree).
        let nfu = nu * 512.0f32
        let nfv = nv * 512.0f32
        let nremu = nfu - nfu.to_u64().to_f32()
        let nremv = nfv - nfv.to_u64().to_f32()
        if nremu >= 0.01f32 && nremu <= 0.99f32 && nremv >= 0.01f32 && nremv <= 0.99f32 {
            let nf1 = pcf_expect(ndr3.view_of(), nu, nv, nrz, 1u64)
            if nf1 > 0.0f32 && nf1 < 1.0f32 {
                npenx = nrx
                npenf = nf1
                npen_ok = 1u64
            }
        }
        nrx = nrx + 0.01f32
    }
    if npen_ok == 0u64 {
        dbg("hdcheck: pcf penumbra probe not found")
        return 1u8
    }
    dbg("[hdcheck-blood] pcf pen x=${npenx} f=${npenf}")
    // (4) Viz measurements: deep-shadow / deep-lit / penumbra (one call per
    // probe - no quad overlap). Deep-extreme pixels reuse the R100 Phase-B
    // calibrated positions (V1 -> (24,39), V2 -> (55,32)); the penumbra
    // probe's pixel is computed from the same projection math the C core uses.
    let pd1 = Vec.new<f32>()
    pd1.push(-0.5f32)
    pd1.push(-0.5f32)
    pd1.push(-3.5f32)
    if !niubee.host.hd_shadow_viz_pcf(pd1.view_of(), 1u64, vpv.view_of(), 1.0f32) {
        dbg("hdcheck: pcf viz deepsh refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: pcf viz deepsh composite failed")
        return 1u8
    }
    let bpd1 = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bpd1)
    let w1p = (39u64 * 64u64 + 24u64) * 4u64
    let pd2 = Vec.new<f32>()
    pd2.push(1.5f32)
    pd2.push(0.0f32)
    pd2.push(-3.5f32)
    if !niubee.host.hd_shadow_viz_pcf(pd2.view_of(), 1u64, vpv.view_of(), 1.0f32) {
        dbg("hdcheck: pcf viz deeplit refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: pcf viz deeplit composite failed")
        return 1u8
    }
    let bpd2 = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bpd2)
    let w2p = (32u64 * 64u64 + 55u64) * 4u64
    let pd3 = Vec.new<f32>()
    pd3.push(npenx)
    pd3.push(-0.5f32)
    pd3.push(-3.5f32)
    if !niubee.host.hd_shadow_viz_pcf(pd3.view_of(), 1u64, vpv.view_of(), 1.0f32) {
        dbg("hdcheck: pcf viz pen refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: pcf viz pen composite failed")
        return 1u8
    }
    let bpd3 = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bpd3)
    // Penumbra probe's screen pixel (the C core's placement math).
    let npx0 = vpv[0] * npenx + vpv[4] * (-0.5f32) + vpv[8] * (-3.5f32) + vpv[12]
    let npx1 = vpv[1] * npenx + vpv[5] * (-0.5f32) + vpv[9] * (-3.5f32) + vpv[13]
    let npx3 = vpv[3] * npenx + vpv[7] * (-0.5f32) + vpv[11] * (-3.5f32) + vpv[15]
    let nnx = npx0 / npx3
    let nny = npx1 / npx3
    let npxf = (nnx * 0.5f32 + 0.5f32) * 64.0f32
    let npyf = (0.5f32 - nny * 0.5f32) * 64.0f32
    let w3p = (npyf.to_u64() * 64u64 + npxf.to_u64()) * 4u64
    let fshp = bpd1[w1p + 2u64]
    let flip = bpd2[w2p + 2u64]
    let fpenp = bpd3[w3p + 2u64]
    dbg("[hdcheck-blood] pcf viz sh=${fshp} lit=${flip} pen=${fpenp}")
    // Deep extremes converge EXACTLY (bytes 0 / 255).
    if fshp != 0u8 || bpd1[w1p + 1u64] != 0u8 || bpd1[w1p] != 0u8 {
        dbg("hdcheck: pcf deep-shadow not 0 (${fshp})")
        return 1u8
    }
    if flip != 255u8 || bpd2[w2p + 1u64] != 255u8 || bpd2[w2p] != 255u8 {
        dbg("hdcheck: pcf deep-lit not 255 (${flip})")
        return 1u8
    }
    // Penumbra: strictly intermediate + oracle match (+-1 UNORM rounding).
    let epbp = npenf * 255.0f32
    let dpbp = if fpenp.to_f32() > epbp { fpenp.to_f32() - epbp } else { epbp - fpenp.to_f32() }
    if dpbp > 1.0f32 {
        dbg("hdcheck: pcf penumbra off oracle (got=${fpenp} want=${epbp})")
        return 1u8
    }
    if fpenp == 0u8 || fpenp == 255u8 {
        dbg("hdcheck: pcf penumbra not intermediate (${fpenp})")
        return 1u8
    }
    // Two-point monotonicity mirror (direction documented: lit > pen > shadowed).
    if !(flip.to_f32() > fpenp.to_f32()) || !(fpenp.to_f32() > fshp.to_f32()) {
        dbg("hdcheck: pcf monotonicity broken sh=${fshp} pen=${fpenp} lit=${flip}")
        return 1u8
    }
    // (5) Main-pipeline opt-in: binary baseline, PCF frame, knob-off restore.
    if !niubee.host.hd_shadow_set_pcf(0, niubee.host.HD_PCF_RADIUS_DEF) {
        dbg("hdcheck: pcf set off refused")
        return 1u8
    }
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, vpv.view_of(), lv.view_of(), 1.0f32, 1) {
        dbg("hdcheck: pcf bin draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: pcf bin composite failed")
        return 1u8
    }
    let bbA = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bbA)
    if !niubee.host.hd_shadow_set_pcf(1, niubee.host.HD_PCF_RADIUS_DEF) {
        dbg("hdcheck: pcf set on refused")
        return 1u8
    }
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, vpv.view_of(), lv.view_of(), 1.0f32, 1) {
        dbg("hdcheck: pcf pcf-draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: pcf pcf-composite failed")
        return 1u8
    }
    let bbB = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bbB)
    // Deep-extreme pixels IDENTICAL between frames (the R100 Phase-C
    // shadowed (53,16) / lit (20,55) receiver positions - both deep inside
    // their shadow/lit regions, far from every penumbra band).
    let nps = (16u64 * 64u64 + 53u64) * 4u64
    let npl = (55u64 * 64u64 + 20u64) * 4u64
    let ndsh = 0u64
    let ndli = 0u64
    let ncc = 0u64
    while ncc < 4u64 {
        if bbA[nps + ncc] != bbB[nps + ncc] { ndsh = ndsh + 1u64 }
        if bbA[npl + ncc] != bbB[npl + ncc] { ndli = ndli + 1u64 }
        ncc = ncc + 1u64
    }
    if ndsh != 0u64 || ndli != 0u64 {
        dbg("hdcheck: pcf deep pixels differ bin vs pcf (sh=${ndsh} li=${ndli})")
        return 1u8
    }
    // The frame DIFFERS somewhere: the cube scene's shadow edges soften (the
    // main-pipeline soft witness at Blood level; the dedicated penumbra-pixel
    // teeth live in the C harness leg).
    let nfdiff = 0u64
    let nfi = 0u64
    while nfi < n {
        if bbA[nfi] != bbB[nfi] { nfdiff = nfdiff + 1u64 }
        nfi = nfi + 1u64
    }
    dbg("[hdcheck-blood] pcf mainpix deep identical framediff=${nfdiff}")
    if nfdiff == 0u64 {
        dbg("hdcheck: pcf frame identical to binary (no soft edges)")
        return 1u8
    }
    // Knob-off restore: BYTE-IDENTICAL to the binary baseline (neutrality).
    if !niubee.host.hd_shadow_set_pcf(0, niubee.host.HD_PCF_RADIUS_DEF) {
        dbg("hdcheck: pcf restore off refused")
        return 1u8
    }
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, vpv.view_of(), lv.view_of(), 1.0f32, 1) {
        dbg("hdcheck: pcf restore draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: pcf restore composite failed")
        return 1u8
    }
    let bbC = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut bbC)
    let nrdiff = 0u64
    let nri = 0u64
    while nri < n {
        if bbA[nri] != bbC[nri] { nrdiff = nrdiff + 1u64 }
        nri = nri + 1u64
    }
    if nrdiff != 0u64 {
        dbg("hdcheck: pcf knob-off restore not byte-identical (nrdiff=${nrdiff})")
        return 1u8
    }
    // ROUND-104 EXTENSION: bias + eye-distance state knobs through the hd_
    // wrappers. Runs LAST (neutrality by construction - every assert above
    // stays byte-identical; both knobs default to the round-100 constants and
    // nothing above calls these entries). Local gates refuse closed BEFORE
    // FFI; the AUTHORITATIVE numeric validation lives C-side (rc 1 -> false).
    // (1) Bias local-gate refusals (negative / above the 0.1 domain cap).
    if niubee.host.hd_shadow_set_bias(-0.5f32) {
        dbg("hdcheck: bias negative not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_bias(0.5f32) {
        dbg("hdcheck: bias >0.1 not refused")
        return 1u8
    }
    // (2) Bias acceptance + the NO-invalidation witness: a fresh shadow render,
    // snapshot, set bias 0.05, read back again - the map must be ELEMENT-WISE
    // EQUAL (bias changes how the map is CONSUMED, not its contents; contrast
    // the light/volume setters' clear-to-all-lit policy - the R103 PCF-knob
    // rationale carried over).
    if !niubee.host.hd_shadow_render(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1) {
        dbg("hdcheck: r104 shadow render refused")
        return 1u8
    }
    let sdrA = Vec.filled<f32>(sres, 0.0f32)
    let snA = niubee.host.hd_shadow_readback(mut sdrA, sres)
    if snA != sres.to_i32() {
        dbg("hdcheck: r104 snapshot count broken snA=${snA}")
        return 1u8
    }
    if !niubee.host.hd_shadow_set_bias(0.05f32) {
        dbg("hdcheck: bias 0.05 refused")
        return 1u8
    }
    let sdrB = Vec.filled<f32>(sres, 0.0f32)
    let snB = niubee.host.hd_shadow_readback(mut sdrB, sres)
    if snB != sres.to_i32() {
        dbg("hdcheck: r104 post-set count broken snB=${snB}")
        return 1u8
    }
    let bii = 0u64
    let bdiff = 0u64
    while bii < sres {
        if sdrA[bii] != sdrB[bii] { bdiff = bdiff + 1u64 }
        bii = bii + 1u64
    }
    if bdiff != 0u64 {
        dbg("hdcheck: bias set invalidated the map (bdiff=${bdiff})")
        return 1u8
    }
    // Restore the default bias (hygiene: module state ends at the defaults).
    if !niubee.host.hd_shadow_set_bias(niubee.host.HD_SHADOW_BIAS_DEF) {
        dbg("hdcheck: bias restore refused")
        return 1u8
    }
    // (3) Eye-distance local-gate refusals (non-positive dist refuses WITHOUT
    // an FFI crossing).
    if niubee.host.hd_shadow_set_eye_dist(0.0f32) {
        dbg("hdcheck: eye dist 0 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_eye_dist(-5.0f32) {
        dbg("hdcheck: eye dist negative not refused")
        return 1u8
    }
    // (4) The joint-validity cross-check lives C-side: dist == near (8) passes
    // the local gate (> 0) but the C entry refuses it (the eye must sit
    // strictly between the configured planes) -> rc 1 -> false here.
    if niubee.host.hd_shadow_set_eye_dist(8.0f32) {
        dbg("hdcheck: eye dist ==near not refused C-side")
        return 1u8
    }
    // (5) Acceptance + invalidation witness: d=30 succeeds and CLEARS the live
    // map to all-lit (moving the eye changes the projection - same policy as
    // the light/volume setters).
    if !niubee.host.hd_shadow_set_eye_dist(30.0f32) {
        dbg("hdcheck: eye dist 30 refused")
        return 1u8
    }
    let sdrC = Vec.filled<f32>(sres, 0.0f32)
    let snC = niubee.host.hd_shadow_readback(mut sdrC, sres)
    if snC != sres.to_i32() {
        dbg("hdcheck: r104 post-eye count broken snC=${snC}")
        return 1u8
    }
    let eii = 0u64
    let enon = 0u64
    while eii < sres {
        if sdrC[eii] != 1.0f32 { enon = enon + 1u64 }
        eii = eii + 1u64
    }
    if enon != 0u64 {
        dbg("hdcheck: eye change did not clear the map (enon=${enon})")
        return 1u8
    }
    dbg("[hdcheck-blood] r104 bias no-invalidation + eye invalidation witnesses green")
    // Restore the default eye distance (hygiene: module state ends at the
    // round-100 defaults for any future legs).
    if !niubee.host.hd_shadow_set_eye_dist(niubee.host.HD_SHADOW_EYE_DIST_DEF) {
        dbg("hdcheck: eye dist restore refused")
        return 1u8
    }
    // ROUND-105 EXTENSION: shadow-map RESOLUTION knob through the hd_ wrapper
    // (gap-analysis top item after R104). Runs LAST (neutrality by construction
    // - every assert above stays byte-identical; the resolution defaults to
    // HD_SHADOW_RES and nothing above calls this entry). Local gates refuse
    // closed BEFORE FFI; the AUTHORITATIVE numeric validation lives C-side
    // (rc 1 -> false). The deep oracle work (penumbra scaling, per-resolution
    // ordering, round-trip byte-identity) lives in the C harness leg 3 section
    // P; this block witnesses the WRAPPER CHAIN: local gates, the staging
    // reset + state-driven readback total, the invalidation clear, and a
    // working render at the new extent.
    // (1) Local-gate refusals (below floor / above cap / zero / negative -
    // none crosses FFI).
    if niubee.host.hd_shadow_set_resolution(127) {
        dbg("hdcheck: res 127 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_resolution(2049) {
        dbg("hdcheck: res 2049 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_resolution(0) {
        dbg("hdcheck: res 0 not refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_resolution(-5) {
        dbg("hdcheck: res -5 not refused")
        return 1u8
    }
    // (2) Live resize to 256: succeeds; the readback count proves the C-side
    // staging reset + state-driven total THROUGH the wrapper chain (256^2, not
    // the 512^2 default).
    if !niubee.host.hd_shadow_set_resolution(256) {
        dbg("hdcheck: res 256 refused")
        return 1u8
    }
    let sres256 = 256u64 * 256u64
    let sdrR = Vec.filled<f32>(sres256, 0.0f32)
    let snR = niubee.host.hd_shadow_readback(mut sdrR, sres256)
    if snR != sres256.to_i32() {
        dbg("hdcheck: r105 post-resize count broken snR=${snR}")
        return 1u8
    }
    // (3) Invalidations witness: the resized map must be all-lit (every texel
    // exactly 1.0 - same policy as the light/volume/eye setters).
    let rii = 0u64
    let rnon = 0u64
    while rii < sres256 {
        if sdrR[rii] != 1.0f32 { rnon = rnon + 1u64 }
        rii = rii + 1u64
    }
    if rnon != 0u64 {
        dbg("hdcheck: resize did not clear the map (rnon=${rnon})")
        return 1u8
    }
    // (4) The render works at the new extent: re-render the cube scene's shadow
    // map and require non-trivial content (some texels below 1.0 - the
    // occluder records its depth at 256 texel density).
    if !niubee.host.hd_shadow_render(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1) {
        dbg("hdcheck: r105 shadow render at 256 refused")
        return 1u8
    }
    let snR2 = niubee.host.hd_shadow_readback(mut sdrR, sres256)
    if snR2 != sres256.to_i32() {
        dbg("hdcheck: r105 post-render count broken snR2=${snR2}")
        return 1u8
    }
    let rtri = 0u64
    let rtriv = 0u64
    while rtri < sres256 {
        if sdrR[rtri] < 1.0f32 { rtriv = rtriv + 1u64 }
        rtri = rtri + 1u64
    }
    if rtriv == 0u64 {
        dbg("hdcheck: r105 256 map trivial after render (no shadows recorded)")
        return 1u8
    }
    dbg("[hdcheck-blood] r105 resize 256 green (count + invalidation + render witnesses)")
    // (5) Restore the default resolution: the readback count returns to
    // HD_SHADOW_RES^2 (the staging lane follows the state back).
    if !niubee.host.hd_shadow_set_resolution(niubee.host.HD_SHADOW_RES.to_i32()) {
        dbg("hdcheck: res restore refused")
        return 1u8
    }
    let sdrS = Vec.filled<f32>(sres, 0.0f32)
    let snS = niubee.host.hd_shadow_readback(mut sdrS, sres)
    if snS != sres.to_i32() {
        dbg("hdcheck: r105 restore count broken snS=${snS}")
        return 1u8
    }
    dbg("[hdcheck-blood] r105 restore 512 green")
    dbg("[hdcheck-blood] checks green caps red=${red_n} blue=${blue_n}")
    return 0u8
}

// Round-100 shadow-leg oracle helpers (throwaway workspace-local): expected
// light-space depth and texel index under the documented convention
// (render3d_common.h): L normalized toward the light, eye L*24, ortho half
// 8 / near 8 / far 40; depth = (24 - dot(L, P) - 8) / 32; texel from the
// s/u light-space basis with the framebuffer v-flip (v 0 = TOP row). f32
// .to_u64() truncates toward zero; every uv here is positive, so truncation
// equals floor.
fn sh_depth(l: niubee.runtime.Vec3, p: niubee.runtime.Vec3) -> f32 {
    let d = 24.0f32 - niubee.runtime.v3_dot(l, p)
    return (d - 8.0f32) / 32.0f32
}

fn sh_texel(l: niubee.runtime.Vec3, e: niubee.runtime.Vec3, s: niubee.runtime.Vec3, u: niubee.runtime.Vec3, p: niubee.runtime.Vec3) -> u64 {
    let dv = niubee.runtime.v3_sub(p, e)
    let vx = niubee.runtime.v3_dot(dv, s)
    let vy = niubee.runtime.v3_dot(dv, u)
    let nu = (vx / 8.0f32) * 0.5f32 + 0.5f32
    let nv = 0.5f32 - (vy / 8.0f32) * 0.5f32
    let tx = (nu * 512.0f32).to_u64()
    let ty = (nv * 512.0f32).to_u64()
    return ty * 512u64 + tx
}

// Round-102 fog oracle helpers (throwaway workspace-local): linearize the
// stored depth (NDC-z [0,1], engine projection convention - derivation in
// render3d_common.h) to view distance, and clamp a value into 0..1. Pure f32
// arithmetic; mirrors the C harness's fog_linearize/fog_clamp01 oracles.
fn fog_lin(z: f32, zn: f32, zf: f32) -> f32 {
    return 2.0f32 * zn * zf / ((zn + zf) - z * (zf - zn))
}

fn fog_clamp01(v: f32) -> f32 {
    if v < 0.0f32 { return 0.0f32 }
    if v > 1.0f32 { return 1.0f32 }
    return v
}

// Round-103 PCF oracle helper (throwaway workspace-local): expected PCF factor
// under the documented model (render3d_common.h) - box average of the binary
// comparison over the clamped (2r+1)^2 texel neighborhood, lit iff stored >
// rz - 0.002 (textureSampleCompare Less: ref < stored). Mirrors the C harness's
// pcf_oracle and the CPU-lane shadow_sample_pcf tap structure (guarded
// subtraction keeps every intermediate non-negative; u64 throughout). Pure f32
// accumulation, insertion-order iteration, no clock => wasip1-safe.
fn pcf_expect(map: [f32], u: f32, v: f32, rz: f32, r: u64) -> f32 {
    let tx = (u * 512.0f32).to_u64()
    let ty = (v * 512.0f32).to_u64()
    let tcx = if tx >= 512u64 { 511u64 } else { tx }
    let tcy = if ty >= 512u64 { 511u64 } else { ty }
    let cref = rz - 0.002f32
    let rr = if r > 2u64 { 2u64 } else { r }   // defensive cap (domain is [0,2])
    let lit = 0u64
    let tot = 0u64
    let j = 0u64
    while j <= 2u64 * rr {
        // True tap row = tcy + j - rr; the guarded subtraction keeps every
        // intermediate non-negative (the shadow_sample_pcf pattern), then the
        // high edge clamps.
        let dyu = tcy + j
        let sy0 = if dyu >= rr { dyu - rr } else { 0u64 }
        let sy1 = if sy0 >= 512u64 { 511u64 } else { sy0 }
        let k = 0u64
        while k <= 2u64 * rr {
            let dxu = tcx + k
            let sx0 = if dxu >= rr { dxu - rr } else { 0u64 }
            let sx1 = if sx0 >= 512u64 { 511u64 } else { sx0 }
            if map[sy1 * 512u64 + sx1] > cref { lit = lit + 1u64 }
            tot = tot + 1u64
            k = k + 1u64
        }
        j = j + 1u64
    }
    return lit.to_f32() / tot.to_f32()
}
BEOF
(
  cd "$WS"
  blood pkg lock
  blood build hd.check.main --dev -o "$WORK/hdcheck-blood"
  env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/hdcheck-blood"
)

echo "== leg 5: demo3d FX opt-in sustained-loop stage (R96-R105 integration) =="
# REUSES leg 2's binary - the NIUBEE_DEMO3D_FX gate is RUNTIME-only, so this
# leg proves neutrality at the binary level too (one build, two modes). Runs
# LAST per the R101+ neutrality convention. dbg() reports on stderr - merge.
# (a) Default-off silence: re-run default mode; ZERO demo3d-fx lines may
#     appear, the 14-frame line must, and the default BMP snapshot feeds the
#     on-disk neutrality compare below.
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/demo3d" > "$WORK/default2.log" 2>&1
if grep -q "demo3d-fx" "$WORK/default2.log"; then
  echo "FAIL: leg 5 default mode printed demo3d-fx lines (gate leaked)"
  exit 1
fi
if ! grep -q "rendered 14 frames" "$WORK/default2.log"; then
  echo "FAIL: leg 5 default mode lost the 14-frame line"
  exit 1
fi
cp /tmp/demo3d-cube.bmp "$WORK/demo3d-default.bmp"
echo "leg 5a ok: default mode silent + 14 frames"
# (b) FX mode: run with the gate ON and assert every witness line with
#     non-trivial numeric teeth.
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" NIUBEE_DEMO3D_FX=1 "$WORK/demo3d" > "$WORK/fx.log" 2>&1
if ! grep -q "rendered 14 frames" "$WORK/fx.log"; then
  echo "FAIL: leg 5 FX mode lost the 14-frame count"
  exit 1
fi
if ! grep -q "demo3d-fx: enabled" "$WORK/fx.log"; then
  echo "FAIL: leg 5 FX mode did not enable (env gate broken?)"
  exit 1
fi
if ! grep -q "demo3d-fx: knobs ok" "$WORK/fx.log"; then
  echo "FAIL: leg 5 knob-configuration witness missing"
  exit 1
fi
if ! grep -q "wrote /tmp/demo3d-cube-fx.bmp" "$WORK/fx.log"; then
  echo "FAIL: leg 5 FX BMP write witness missing"
  exit 1
fi
# W1: shadow-map texel count (readback lane inside the sustained loop) > 0.
STEX=$(sed -n 's/.*shadow texels=\([0-9][0-9]*\)\/[0-9]* recorded/\1/p' "$WORK/fx.log" | head -1)
if [ -z "$STEX" ] || [ "$STEX" -le 0 ]; then
  echo "FAIL: leg 5 shadow-texel witness missing or trivial (STEX='$STEX')"
  exit 1
fi
# W3: PCF-viz intermediate pixel count > 0 (strictly-intermediate grayscale
# where the binary viz can only write 0/255 - the penumbra probe cluster
# straddles the predicted x=-1.625 silhouette edge).
PINTER=$(sed -n 's/.*pcf viz intermediate pixels=\([0-9][0-9]*\) .*/\1/p' "$WORK/fx.log" | head -1)
if [ -z "$PINTER" ] || [ "$PINTER" -le 0 ]; then
  echo "FAIL: leg 5 PCF-penumbra witness missing or trivial (PINTER='$PINTER')"
  exit 1
fi
# W4: fog shift > 0 at the cleared-background probe pixel (factor 1 there
# forces the pure fog color - a zero shift would mean an inert fog pass).
FSHIFT=$(sed -n 's/.*shift=\([0-9][0-9]*\)$/\1/p' "$WORK/fx.log" | head -1)
if [ -z "$FSHIFT" ] || [ "$FSHIFT" -le 0 ]; then
  echo "FAIL: leg 5 fog-shift witness missing or trivial (FSHIFT='$FSHIFT')"
  exit 1
fi
echo "leg 5b ok: FX witnesses (texels=$STEX pcf-inter=$PINTER fog-shift=$FSHIFT)"
# (c) On-disk neutrality: the FX run must leave the DEFAULT BMP byte-identical
#     AND its own BMP must differ from it (the stage is additive, not inert).
if ! cmp -s "$WORK/demo3d-default.bmp" /tmp/demo3d-cube.bmp; then
  echo "FAIL: leg 5 FX run mutated the default BMP (neutrality broken)"
  exit 1
fi
if [ ! -f /tmp/demo3d-cube-fx.bmp ]; then
  echo "FAIL: leg 5 FX BMP missing"
  exit 1
fi
if cmp -s "$WORK/demo3d-default.bmp" /tmp/demo3d-cube-fx.bmp; then
  echo "FAIL: leg 5 FX BMP identical to default (stage inert?)"
  exit 1
fi
echo "leg 5c ok: default BMP untouched across the FX run; FX BMP differs"

echo "host-depth-check: all legs green (native $OS)"
