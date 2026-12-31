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
#          ROUND 107 EXTENSION (GPU-lane PBR - Cook-Torrance GGX): section Q
#          runs LAST (R101-R105 neutrality convention). The host lane's mesh
#          pipeline gains an OPT-IN PBR fragment variant (fs_mesh_pbr - a
#          line-by-line WGSL port of runtime/material.blood pbr_shade :119-185,
#          wrapped in the documented composition: additive ambient floor +
#          shadow-factor multiplication; per-pixel view direction reconstructed
#          from a C-side null-space camera-position extraction out of the draw's
#          view_proj). Q0 restores the shadow state defaults + clears the map
#          all-lit and SELF-PINS the harness's C oracle port against
#          pbr_tests.blood's hand-computed constants (D-peak 4/pi, Schlick
#          0.5509296, degenerate fallbacks, clamp equivalence) BEFORE any GPU
#          comparison trusts it. Q1 CROSS-LANE PARITY (the core witness): a
#          3x3 metallic x roughness grid ({0,0.5,1} x {0.1,0.5,1}) under TWO
#          light configurations (frontal (0.1,0.15,1) + oblique (0.5,0.8,0.3),
#          both RAW/unnormalized - the GPU lane normalizes internally like the
#          CPU kernel), albedo (0.7,0.2,0.4), ambient 0: every probe pixel's
#          readback byte must match the C-oracle's UNORM byte within +-1
#          (R102 fog oracle technique), with a non-vacuity guard (informative
#          probes exist) and a max-diff report. LIGHT BUNDLING (deviation W6,
#          discovered by the pre-verification probe): the GPU lane uses the
#          per-draw light uniform for BOTH kernel roles (direction normalized,
#          color RAW - mirroring fb_draw_mesh_3d_sw_pbr's pbr_shade(..., vd,
#          ln, light, ...) call shape), so the oracles pass light_color = the
#          raw light vector, NOT white - the first probe run mismatched exactly
#          this way (gpu (18,9,6) vs white-color oracle (36,11,21)) and the
#          bundled-color oracle reproduced the GPU bytes EXACTLY. Q2 DEGENERATE
#          battery: zero-normal quad -> base color; zero light -> base color;
#          facing guard (light below the surface) -> exact zero; the mirror-
#          delta SUB-ULP divergence PINNED (r=0 near-frontal: the CPU lane at
#          mathematically exact N.H==1 returns base per material.blood:156-157,
#          the GPU lane's interpolated N.H is 1-delta so den>0 and D=a2/(pi*
#          den^2)=0 -> DIFFUSE-ONLY result - documented divergence, both lanes'
#          behaviors pinned, pbr_tests keeps the CPU side). Q3 CLAMP
#          EQUIVALENCES (R87 suite 2d mirror): frames at (m=2,r=-1) and
#          (m=1,r=0) BYTE-IDENTICAL, and (m=-1,r=2) == (m=0,r=1) BYTE-IDENTICAL
#          (the setter accepts finite out-of-domain values; the shader clamps
#          exactly like pbr_shade :121-122 - documented deviation from the
#          refuse-out-of-domain convention). Q4 ambient composition witness
#          (additive floor, sw3d precedent). Q5 saturation + bounds: the D-peak
#          configuration (white metal r=0.5 frontal) outputs ~1.27 -> UNORM
#          clamps to EXACTLY 255 (documented super-unit behavior); frame scans
#          stay inside [0,255] with content present. Q6 setter refusals (NaN/
#          inf components, enabled outside {0,1}, NULL host via the core
#          entries) -> rc 1 with BEHAVIORAL no-mutation proofs (a refused set
#          leaves the next redraw byte-identical). Q7 RESIZE REBUILD with the
#          PBR bind group live (the round-104 stale-handle trap family): the
#          PBR variant's bind group captures the shadow view, so it joins the
#          resolution-resize rebuild list - a resize while PBR is ON must keep
#          drawing (frame identical: the rebuilt bind group samples the new
#          all-lit view). Q8 ROTATED-MODEL view-direction witness: vp =
#          P*V*rot_y(30deg) with an OFF-AXIS eye (3,2,5) - the extraction must
#          return R^-1*E (model-aware), witnessed through parity at the
#          projected-quad-center pixel with a ray-plane object-position oracle;
#          plus the cam-sensitivity non-vacuity witness (a perturbed-cam oracle
#          diverges measurably at a sharp point where the GPU matches the
#          known-eye oracle - the V-reconstruction path has teeth). Q9
#          NEUTRALITY: knob OFF redraws BYTE-IDENTICAL to the Q0 baseline
#          (standing-baseline convention) and the PBR frame DIFFERS from it
#          (additive, not inert). The new WGSL (kMesh3dPbrWgsl) was pre-verified
#          on real Metal via a standalone probe BEFORE wiring (abort-trap
#          discipline): module parse + 7-binding layout (incl. the unused-but-
#          bound atlas entries) + depth-stencil pipeline + bind group + draws +
#          resize rebuild + knob-off neutrality, all green on macOS arm64 /
#          wgpu-native v29; the probe ALSO caught the light-bundling convention
#          (W6 above). CAP-BIT DECISION: NO new capability bit (round-101..104
#          precedent - the PBR variant adds no resource/usage SHAPE; prerequisite
#          is bit0, the draw path). Per-host wrapper field audit: mac/linux
#          width/height from NHCtx ow/oh (cast u32), win from client_w/client_h
#          (native u32) - verified per file, NOT a mechanical copy (R102 lesson).
#          ROUND 108 EXTENSION (MULTI-LIGHT SHADOW SLOTS): section R runs LAST
#          (R101-R107 neutrality convention). The shadow channel generalizes from
#          its singleton state model to NH3D_MAX_SHADOW_LIGHTS = 2 PER-LIGHT
#          SLOTS: slot 0 IS the former singleton (every un-indexed entry operates
#          on it - the standing baselines above prove neutrality byte-for-byte);
#          slot 1 carries an independent direction / volume / eye / bias and its
#          own shadow texture + view (LAZY, ISOLATED - created on first indexed
#          use, failing closed within that entry); the RESOLUTION stays SHARED
#          (per-slot resolution documented as follow-up). CAP-BIT DECISION: NO
#          new capability bit (slot 1 adds no resource/usage/pipeline SHAPE -
#          same format+usage triple, same pipeline/sampler/layouts; bit3 keeps
#          its round-100 meaning). DRAW CONSUMPTION MODEL: per-draw light index
#          via the additive sibling entry nh3d_draw_mesh_list_at (the shader is
#          UNCHANGED - the selected slot's view binds in the draw's bind group
#          and its light view-proj rides the VP uniform); chosen over factor
#          composition (new WGSL + composition rule) and per-count pipeline
#          variants. R0 TWO-LIGHT SCENE (receiver (0,0,-6) hs 2.5 + occluders
#          (0.75,0,-3)/(2.25,0,-3) hs 0.5): both slots' maps rendered - slot 0
#          under the DEFAULT light, slot 1 under L1 = normalize(1,0,1) - with
#          per-slot closed-form oracles (light+resolution-parameterized
#          sh_texel_lv / sh_expected_depth_v): each occluder's texel matches its
#          OWN light's expected depth (occA L0 0.582900 vs 0.582864, occB L0
#          0.571803 vs 0.571816, occA L1 0.550064 vs 0.549718, occB L1 0.516861
#          vs 0.516573); STRUCTURAL IDENTITY x4 (each shadow center shares its
#          occluder's light ray -> same texel, exact rational displacement: L0
#          dz*(0.25,0.25), L1 dz*(1,0)); ordering (occluder depth strictly below
#          receiver depth) x4; the two maps differ element-wise (36910/262144
#          texels - independent lights record different geometry); per-slot
#          cleared-background texels exactly 1.0. R1 PER-SLOT INDEPENDENCE:
#          changing slot 1's light AND volume leaves slot 0's map BYTE-IDENTICAL
#          (element-wise full compare, diff=0) while slot 1's map clears to
#          all-lit (per-slot invalidation); the per-slot bias setters clear
#          NOTHING (consumption, not contents). R2 INVALID-SLOT REFUSALS: slot
#          >= cap and negative across ALL NINE indexed entries -> rc 1 (rc 0 for
#          the readback COUNT form) with element-wise no-mutation proofs of BOTH
#          maps and the scene target. R3 RESIZE REBUILD EXTENSION (Q7-style
#          resize-while-live, per slot, ALL LANES LIVE): slot 1's binary/PCF/PBR
#          draw bind groups AND both viz bind groups made live first, then
#          set_resolution(256) recreates BOTH textures and rebuilds every
#          capturing bind group (the TEN-site list: five lanes x two slots) with
#          the new views passed explicitly; both maps read back at 256^2
#          all-lit; both re-render at 256 with per-slot oracle ordering +
#          structural identity (occA L0 0.582655, occA L1 0.549574) and per-slot
#          draw witnesses through the REBUILT groups; restore 512 + re-render
#          BYTE-IDENTICAL to the pre-resize snapshots (round-trip diff=0 per
#          slot). R4 CONSUMPTION MODEL: the SAME scene drawn twice differing
#          ONLY in light_slot - three receiver pixels each provably modulated by
#          their OWN slot's map: (0,-0.75,-6) black under slot 0 / blue under
#          slot 1; (-2.25,0,-6) and (-0.75,0,-6) blue under slot 0 / black under
#          slot 1 (measured: slot0 (32,38)=0,0,0 (11,32)=255,0,0 (25,32)=255,0,0;
#          slot1 inverted exactly). R5 restore hygiene. CASCADE STRETCH decision:
#          NOT shipped - true cascades need per-fragment range selection (a
#          multi-texture fragment stage = new WGSL + new bind-group shapes); the
#          shipped model supports manual per-draw range selection cheaply (same
#          direction, different volumes, slot picked per draw) - documented
#          follow-up. ABORT-TRAP PRE-VERIFICATION (house discipline): the
#          dual-slot lifecycle was probed on real Metal via a STANDALONE program
#          BEFORE wiring - two 512 Depth32Float textures + views + creation-time
#          clears, ONE shared fragment-less pipeline used by TWO bind groups
#          (dedicated uniforms), renders from TWO light POVs, per-slot comparison
#          sampling through per-slot bind groups, per-slot staging readbacks,
#          the resize lifecycle (recreate + explicit-view rebuild + swap +
#          dependency-order release + dual staging reset + dual clear), post-
#          resize render/readback/viz per slot, churn 256->512->384 - ALL GREEN.
#          The probe CAUGHT THREE data-misuse bugs before any wiring: (1) an
#          index-buffer overflow from a conflated vertex/index base parameter in
#          the probe's quad builder (mesh-1 vertices written past the 8-vertex
#          stream, clobbering the index buffer with float bit patterns - the
#          corrupted-index draw rendered EMPTY without aborting, proving the
#          oracle-based readback witnesses are what catch such corruption);
#          (2) a missing matrix z-term in a probe transform (a viz read came
#          back lit where shadowed was provable); (3) undersized SetIndexBuffer/
#          SetVertexBuffer ranges that ABORTED validation loudly ("Index 12
#          extends beyond limit 6") - the trap family firing exactly as designed.
#          ROUND 109 EXTENSION (GPU-LANE CASCADE SHADOWS): section S runs LAST
#          (R101-R108 neutrality convention). True cascades ship: ONE light's
#          ortho volume divides into NH3D_CASCADE_RANGES = 2 view-distance bands
#          (the CPU-lane precedent split formula - runtime/shadow_cascade.blood
#          cascade_split_distances, n = 2 - applied to the slot's CURRENT volume:
#          mid = (1-blend)*(near+far)/2 + blend*sqrt(near*far), endpoints exact,
#          DERIVED state recomputed at use time so a later volume set retunes the
#          split automatically), each band gets its OWN depth target rendered
#          from a band-EXTENDED light view-proj (range 0: [near, mid+band], range
#          1: [mid-band, far] - the OVERLAP extension keeping both maps meaningful
#          across the blend band), and the main pipeline's fragment stage selects
#          the band PER FRAGMENT by the fragment's LIGHT-AXIS view distance (vd =
#          near + lsp.z*(far-near) - affine-exact under the ortho, computed from
#          the fragment's EXISTING lsp interpolant with the slot's FULL-RANGE
#          view-proj riding vp.lvp UNCHANGED) with a LINEAR CROSSFADE over the
#          pinned band (half-width = NH3D_CASCADE_BLEND_FRAC * min(span0, span1),
#          FRAC = 0.05 -> total band = 10% of the shorter adjacent band's span;
#          hard select outside, mix(s0, s1, t) inside). Opt-in per-slot knob
#          (nh3d_shadow_set_cascade(_at), DEFAULT OFF = byte-identical; blend
#          refused outside [0,1] - house convention, the CPU kernel's clamp stays
#          kernel-level); precedence PBR > cascade > PCF > binary; NO new cap bit
#          (round-101..108 precedent - same format+usage triple, lazy caller-
#          driven liveness, the slot-1 rationale); the capture-site audit extends
#          TEN -> TWELVE (the two cascade draw bind groups join the resize
#          rebuild list; rollback complete; both cascade staging lanes reset; the
#          extended nh3d_shadow_clear_slot clears live cascade textures with the
#          setters' invalidation policy). S0 PER-RANGE ORACLE (the probe-verified
#          scene: receiver (0,0,-6) hs 2.5, occluders O_A (1.81,0,-3) hs 1.0 and
#          O_B (2.25,2.22,-3) hs 0.5; volume half 8 / near 22 / far 40, eye stays
#          default 24; blend 0.75 -> mid = 29.998596, band = [29.598667,
#          30.398525]): each occluder's range-0 texel matches its band-extended
#          oracle (occA=0.524220 want=0.524117, occB=0.449452 want=0.449464);
#          the CLIP SIGNATURE - O_A (vd 26.24) clips out of range 1's z-range and
#          its range-1 texel reads cleared 1.0 EXACTLY (its shadow-center also
#          falls below range 1's extended near plane); receiver self-depths in
#          both maps at parallelogram-tested footprint-exterior points (recvQ=
#          0.911905 want=0.911690, recvR=0.082609 want=0.082641); maps differ
#          element-wise (24097/262144 - independent z-bands record different
#          geometry); cleared backgrounds exactly 1.0; NO negative depths (the
#          vd<near exclusion). S1 SELECTION + SEAM: light (0,0,0) + ambient 1.0
#          -> color = albedo * factor (pure readout); the cascade frame differs
#          from the binary baseline (framediff=324 - additive, not inert); the
#          PIXEL-EXACT oracle chain (s_pixel_expect_sh reproduces the fragment's
#          SCREEN-AFFINE-interpolated inputs from the pixel center - barycentrics
#          within the receiver's triangle -> vertex lsp interpolation -> vd/su/
#          texel -> branch logic; on the planar receiver this equals the
#          pixel-center world-point value, probe-verified) pins: selB0 (receiver
#          (1.5,1.5,-6), O_B-shadowed hard band 0, vd 28.95) B=0 oracle=0; selB1
#          ((-1.7,-1.7,-6), hard band 1, vd 30.46, range 1 empty at the
#          occluders' texels) B=255 oracle=255; the SEAM SCAN along the vd-
#          gradient line Q(t) = (1.06,-0.75,-6) + t*(-1,-1,0)/sqrt(2) (O_A's
#          shadow center, vd 29.5837 - its footprint [29.11, 30.05] in vd covers
#          the hard-band-0 window AND the lower band): 38 pixels, 23 strictly-
#          intermediate, 22 continuity-checked, 0 bad - every pixel matches the
#          crossfade oracle (+-2 UNORM) AND the pure-crossfade subsequence is
#          continuous within the blend slope (footprint-edge jumps are geometry,
#          gated out by the intermediate test, still pinned exactly by the
#          per-pixel oracle). S2 INDEPENDENCE (the R109 R1 technique mapped to
#          the cascade model - ranges share the slot's light/volume state BY
#          DESIGN, the splits derive from it): changing slot 1's light AND volume
#          leaves slot 0's cascade maps BYTE-IDENTICAL (diff=0) while slot 1's
#          clear all-lit (per-slot invalidation extended to cascade textures);
#          the dedicated staging buffer's sequential reuse across ranges leaves
#          range 0 identical. S3 RESIZE REBUILD (cascade lanes live): slot 1's
#          cascade draw bind group made live first (all-lit witness through the
#          new group), set_resolution(256) recreates BOTH slots' cascade textures
#          + rebuilds the twelve sites with explicit views, both cascade staging
#          lanes reset (readback at 256^2 proves it), targets clear all-lit,
#          re-render at 256 + oracle (occA=0.524245 want=0.524117) + draw
#          witnesses through the REBUILT group (resolution-independent outcomes:
#          selB0 black / selB1 blue), restore 512 + re-render BYTE-IDENTICAL
#          (round-trip diff=0). S4 NEUTRALITY: cascade-off redraw BYTE-IDENTICAL
#          to the S1 baseline (framediff=0). S5 REFUSALS: enabled outside {0,1}
#          / blend < 0 / > 1 / NaN / inf / slot out of range / render slot forms
#          / readback slot+range forms (COUNT 0) -> rc 1 (rc 0) with element-wise
#          no-mutation proofs of BOTH slots' cascade maps AND the scene target
#          (diff=0/0). ABORT-TRAP PRE-VERIFICATION (house discipline): the new
#          WGSL (8-binding multi-texture fragment stage: two depth textures +
#          comparison sampler + CascU + BiasU), the cascade render lifecycle
#          (two band-extended view-projs into two targets), the per-range
#          readbacks, the seam crossfade pixel-exactness, and the resize
#          lifecycle were probed on real Metal via a STANDALONE program BEFORE
#          wiring - ALL GREEN. The probe CAUGHT FIVE trap-class bugs before any
#          wiring: (1) entry-point string-length errors TWICE ('fs_mesh_cascade'
#          is 15 chars not 14, 'fs_mesh_cdebug' 14 not 13 - truncated names abort
#          pipeline creation, the house trap family); (2) the R108 probe's own
#          conflation trap recurring in the probe's quad builder (add_quad's
#          base_v offsets BOTH the vertex stream and the index values - passing
#          it nonzero alongside a pointer offset wrote mesh-1 vertices past the
#          stream, clobbering the index buffer with float bit patterns; the
#          corrupted-index draw rendered EMPTY WITHOUT aborting); (3) a
#          COPY_BYTES_PER_ROW_ALIGNMENT violation on an 8x8 atlas upload (32-byte
#          rows abort; padded to 256 - the production constant); (4) a
#          queueWriteBuffer target missing COPY_DST (usage-flag abort); (5) the
#          SILENT corruption class - vp[15] = 1.0 instead of 0.0 in the probe's
#          inline perspective upload: w_clip = d+1 compressed EVERY rasterized
#          footprint by d/(d+1), producing systematic oracle offsets growing with
#          distance from screen center AND an occluder footprint bleeding into
#          probe pixels - caught ONLY by the readback oracles (no abort, no
#          visible error). Two further probe-side lessons recorded: the
#          pixel-exact oracle must reproduce the fragment's SCREEN-AFFINE
#          interpolant chain (vertex lsp barycentric interpolation), and
#          footprint-membership tests must use the FULL parallelogram (a
#          center-distance heuristic misjudged a point inside O_A's right edge -
#          light_x 3.395 within [1.513, 3.454] - whose texel correctly held the
#          occluder's depth). CAP-BIT DECISION: NO new capability bit (documented
#          in render3d_common.h's cascade section).
#          ROUND 112 EXTENSION (GPU-LANE EMISSION PARITY - closes the R108
#          PBR-arc residual): section T runs LAST (R101-R109 neutrality
#          convention). The CPU lane's mat_shade_pbr (runtime/material.blood
#          :193-200) adds the emission triplet PER CHANNEL AFTER the pbr_shade
#          sum (v3(c.x + m.emission_r, ...) at :199) - NO clamp, NO guard, on
#          EVERY kernel return path; the GPU lane carried no emission field
#          anywhere (the R108 residual: "mat_shade_pbr's +emission convention
#          unreachable GPU-side"). The fix: a SIBLING setter entry
#          (nh3d_set_material_emission_3d / hd_set_material_emission - additive-
#          only discipline, no existing signature changes; module state, DEFAULT
#          ZERO = inert until used) + the fs_mesh_pbr W7 term (emission added
#          PER CHANNEL AFTER the host-lane composition on EVERY return path -
#          unshadowed/unfloored, mirroring the CPU lane's outside-everything
#          addition; self-emissive light is physically unshadowed) + the MatU
#          uniform growth 48B -> 64B (sixteen plain f32 fields; er@48 eg@52
#          eb@56 pad@60 - the FogP no-padding-trap pattern continues; binding 5
#          UNCHANGED, same buffer object, larger size in BOTH bind-group
#          creation sites; the VP 144B layout untouched). DOMAIN (mirrors the
#          CPU contract EXACTLY): ANY FINITE value accepted - PASS-THROUGH with
#          NO clamp (material.blood:199 adds the raw f32 fields verbatim -
#          negative/>1 shade verbatim, the UNORM store clamps, the Q5 class);
#          DIFFERENT from metallic/roughness (shader-clamped because pbr_shade
#          :121-122 clamps them - emission has NO kernel-side clamp to mirror);
#          NON-FINITE refused fail-closed (the house setter convention; the
#          CPU lane's NaN pass-through stays CPU-side only - the same documented
#          divergence class as nh3d_set_material). Section T's five levels:
#          T0 state hygiene (shadow defaults + all-lit clear - the Q0 pattern);
#          T2 INERTNESS (neutrality level b) runs BEFORE T1 so the "never set"
#          path is genuine: PBR ON + emission at its default zero reproduces the
#          PRE-CHANGE PBR output BYTE-IDENTICALLY (the standing Q9 frame qdg -
#          untouched by R/S, verified by inspection), both via the module
#          default AND explicitly zero; T1 PARITY with emission: the Q witness
#          scene, ambient 0 (bare kernel + em), grid = 3 emission points {(0,0,0)
#          zero, (0.1,0.2,0.1) mid, (2.0,-1.0,0.5) saturated/negative channels}
#          x 2 lights (qL1 frontal + qL2 oblique, RAW - W6 bundling) x 2 m/r
#          configs {(0,1),(0.5,0.5)}, oracle = the SELF-PINNED pbr_oracle C port
#          + em PER CHANNEL (the engine's OWN mat_shade_pbr:199 convention),
#          +-1 UNORM tolerance + non-vacuity guards + the mid-vs-zero delta
#          teeth (an inert term collapses the delta - the R110 lesson applied
#          to the full harness path); T3 refusals (NaN/+-inf per channel, NULL
#          host core -> rc 1; out-of-domain FINITE ACCEPTED - the pass-through
#          domain pinned; behavioral no-mutation proof); T4 NEUTRALITY (level
#          a): knob OFF redraws BYTE-IDENTICAL to the standing Q0 Lambert
#          baseline (the default pipeline never reads MatU - invisible by
#          construction, pinned empirically) + restore hygiene. ABORT-TRAP
#          PRE-VERIFICATION (the house discipline): the new WGSL was probed on
#          macOS arm64 / wgpu-native v29 via a STANDALONE real-Metal program
#          BEFORE wiring - module parse, the 64B MatU bind-group entry
#          validation, per-channel READBACK oracles proving er/eg/eb are
#          actually read (the R110 vp[15] silent-corruption lesson: uniform-
#          block edits get readback witnesses, not rc checks), emission-zero
#          inertness, out-of-domain UNORM clamp (2,-1,0.5) -> (255,0,255), and
#          BOTH early-return emission paths (facing -> em; degenerate -> base+em)
#          - ALL GREEN on the first shipped-string run (the probe's WGSL string
#          is byte-identical to kMesh3dPbrWgsl, verified by extraction diff).
#          The probe ALSO caught three PROBE-SCENE validation traps during its
#          own development (same-pass depth sample+write usage conflict x2,
#          staging-buffer usage flags) - none reachable in the shipping lane
#          (its architecture already separates the shadow map from the scene
#          depth attachment), but they re-prove the probe-before-wiring value.
#          CAP-BIT DECISION: NO new capability bit (round-101..109 precedent -
#          a larger uniform buffer adds no resource/usage SHAPE; the lazy-ensure
#          failure isolation is unchanged; prerequisite bit0, the draw path).
#          PER-HOST WRAPPER FIELD AUDIT (R102 lesson, verified per file NOT a
#          mechanical copy): mac/linux nh3d_set_material_emission_3d fill
#          h.width/h.height from NHCtx ow/oh (cast u32); win from client_w/
#          client_h (native u32, NO cast) - each copied from ITS OWN file's
#          round-107 material wrapper. Win/linux status: pattern-verified against
#          each file's own wrapper + NHCtx struct; NOT compiled here (the mac
#          leg is the primary verification platform; win-offscreen readback gap
#          + no linux toolchain on this machine - the standing header note).
#          T-leg measured values (first green run): T2a/T2b inertness framediff=0
#          (BOTH paths byte-identical to the standing pre-change Q9 frame - the
#          extension is provably inert until used); T1 grid maxdiff=0 over ALL
#          24 probes (EXACT byte agreement - the strongest parity result class
#          the lane produces, matching Q1's maxdiff=0), informative=24/24;
#          per-point table (pi=0 probes): E0 L0 gpu=(18,8,101)=cpu, E0 L1
#          gpu=(28,13,10)=cpu, E1 L0 gpu=(43,59,127)=cpu, E1 L1 gpu=(53,64,35)=
#          cpu, E2 L0 gpu=(255,0,229)=cpu (R saturated >1 -> 255, G negative
#          -> 0, B mid - the pass-through + UNORM-clamp contract pinned on both
#          lanes), E2 L1 gpu=(255,0,137)=cpu; delta teeth dR=25 dG=51 dB=26
#          (the emission term is LIVE, not inert); T3 refusal no-mutation
#          framediff=0; T4 neutrality framediff=0. TEETH (mutation checks, fired
#          + reverted during the round): (A) the T1 oracle mutated to expect NO
#          emission term where provably present (the +em dropped at every grid
#          point): FAIL exit 1 at leg 3 ("T1 parity E1 L0 m=0.0 r=1.0
#          probe(32,32) gpu=(43,59,127) cpu=(18,8,101)" - E0 unaffected as
#          predicted, em=0 makes the mutant invisible there); (B) the T2a
#          inertness bound loosened (== 0 -> != 0): FAIL exit 1 at leg 3
#          ("MUTANT-B (teeth): T2a emission-default-zero PBR frame
#          BYTE-IDENTICAL..." fires on correct data). Both reverted; the final
#          run is green. Every pre-existing leg value stays byte-identical to
#          the documented baselines (leg-3 caps=15, red=784 blue=1332, depth
#          near=230 far=247 bg=255, ..., Q1 grid maxdiff=0 informative=34/36,
#          Q9 neutrality framediff=0 + pbr-vs-lambert framediff=1637, R0-R4,
#          S0-S5, pres occ=0.558970273; leg-4 near=221 far=241, readback
#          0.8685352/0.944802, witness 0.001868546, shadow occ=0.5443425, viz
#          0/255/255, counters red=1296 blue=2541; leg-5 texels=52962 pcf-
#          inter=14 fog-shift=345; leg-6 pbr-dmax=441 inf=3 casc-r0=37455
#          r1=37455 diff=52962 ml-s0=52962 s1=5760 stable=yes) - the new T legs
#          run LAST so neutrality holds by construction. DEFECTS FOUND: none in
#          the shipping code this round (the three probe-scene traps above are
#          probe-development artifacts, documented, never reachable in the
#          lane); the first full harness run was green on the first attempt.
#          ROUND 111 EXTENSION (SUSTAINED-LOOP INTEGRATION OF THE TRIO - PBR +
#          MULTI-LIGHT + CASCADE): the three newest GPU features shipped SINCE
#          R106 with ISOLATED-harness coverage only (sections Q/R/S above); the
#          R106 FX stage proved the sustained-loop pattern catches what isolated
#          legs miss (the R103 cross-lane buffer-reuse class), so this round
#          extends the demo3d FX stage ADDITIVELY (default-neutral: every new
#          call lives under the NIUBEE_DEMO3D_FX gate; the default BMP stays
#          md5-identical) so a sustained 14-frame loop exercises all three per
#          frame with witnesses proving each ran. CHOREOGRAPHY DECISION (the
#          precedence matrix PBR > cascade > PCF > binary means one knob state
#          selects one variant for ALL draws): three SEPARATE passes per frame,
#          APPENDED after R106's existing sequence (nothing above restructured;
#          R106's witnesses all print before the block runs): pass A = PBR draws
#          (material values set ONCE at stage start - albedo (0.5,0.6,0.7),
#          metallic 0.5, roughness 0.5, the documented non-trivial interior
#          point - while the PBR KNOB toggles ON->OFF inside the pass), pass B =
#          cascade draws (knob ON at blend 0.0 - the uniform-split extreme,
#          chosen because the scene's vd span ~[20.8,27.2] STRADDLES the default
#          volume's boundary (mid 24, band [23.2,24.8]): selection AND crossfade
#          run under load and BOTH range maps record substantial content; the
#          mixed-blend formula stays exhaustively covered by section S), pass C =
#          multi-light draws (slot 1's map renders per-frame under the rational
#          tilt normalize(1,0,1) - section R's L1; the SCENE SPLITS: plane draws
#          through slot 0 with shading light lv, cube through slot 1 with shading
#          light ld1 per the R101 caller discipline, so ONE frame carries BOTH
#          slots' modulation simultaneously - both draws run the PCF variant at
#          the restored frame-boundary knob state). The PBR/cascade knob
#          toggles are DELIBERATE churn-under-load stretch witnesses: both knob
#          states render correctly every frame (R106's PCF draws run with
#          PBR/cascade OFF; each pass's draws with their variant selected); NO
#          other mid-stream knob churn (frame-boundary state: PBR off / cascade
#          off / PCF on / material values set). WITNESSES (extending the
#          "demo3d-fx:" prefix; R106's texels/pcf-inter/fog-shift UNCHANGED):
#          W5 PBR parity - the engine's OWN pbr_shade kernel (CPU lane, not a
#          port) oracles the GPU PBR variant at the cube's top-face probe pixel
#          (world (0.2,1.0,-0.1), normal (0,1,0), eye (4,3,5); bundled-light W6
#          convention; ambient-0 bare-kernel draw; the probe pixel is provably
#          LIT - the nearest surface along the light ray there is the top face
#          itself and the 0.004 bias exceeds any sub-texel gradient on the
#          planar face - so the shadow factor is 1 and the expected byte is
#          clamp01(pbr_shade(...)) within +-1; the cube-only clear draw makes
#          the witness self-proving: a wrong-face/background pixel fires the
#          assert; dmax printed in integer milli-units, inf = strictly-
#          intermediate channel count >= 1 against vacuous saturation). W6
#          cascade - per-range readback texel counts > 0 (each range records
#          geometry) + element-wise map difference > 0 (independent z-bands
#          encode the same geometry differently everywhere they overlap OR one
#          clears where the other records - the union footprint). W7 multi-light
#          - BOTH slots' per-slot texel counts > 0 from the dedicated staging
#          lanes (the R109 R4 consumption-flip technique miniaturized to counts)
#          PLUS the slot-0 STABILITY witness: slot 0's main texture count must
#          EQUAL W1's exactly (rendered by R106's pass, untouched by passes A/B
#          - the appended passes do not disturb the R106 lane). GEOMETRIC FACTS
#          pinned by the measured values: r0 == r1 EXACTLY (37455 - the scene
#          is point-symmetric about the origin under the uniform split, so the
#          two half-spaces record equal areas); diff == W1's footprint (52962 -
#          every footprint texel differs: overlap strips encode differently,
#          exclusive strips clear-vs-record); s1 = 5760 CUBE-ONLY texels (slot
#          1's light has ZERO y-component - the ground plane is EDGE-ON to it
#          and projects to zero area; the cube's silhouette is slot 1's entire
#          recorded content - a caller-discipline entry: horizontal lights give
#          horizontal receivers no shadow coverage). ABORT-TRAP PRE-VERIFICATION
#          JUDGMENT (documented deviation from the standalone-probe norm): the
#          per-frame sequence is a STRAIGHTFORWARD COMPOSITION of already-leg-
#          verified calls (PBR draws via the nh3d_draw_mesh_slot path proven by
#          Q1-Q8; cascade render + variant draw by S0-S5 + leg-4 r109; slot-1
#          render + indexed draw by R0-R4 + leg-4 r108; every lazy bind-group
#          creation individually proven), ALL matrices come from the engine's
#          own builders (mat4_perspective/look_at/mul - the probe-side silent-
#          corruption class was hand-built-matrix bugs), and the witness set
#          includes the oracle-parity pixel (catches the silent-corruption
#          class) + fail-closed rc gates (the abort family fires loudly). The
#          fx-stage run IS the real-Metal sustained execution; judgment: no
#          standalone probe needed - first run green on first attempt with every
#          measured value structurally explained (symmetry identities above).
#          LEG 6 greps the new witnesses (runs LAST; leg 5a's default silence
#          untouched). DEFECTS FOUND: none this round - the sustained trio loop
#          ran green on the FIRST attempt (no sequencing/interaction defect in
#          the R103/R105/R108 trap families reproduced; the trio is now
#          sustained-loop-verified alongside R106's shadow+PCF+fog chain).
#          ARC C EXTENSION (USER-EDITABLE SHADERS - the shader-authoring gap):
#          section U runs LAST (R101-R112 neutrality convention). The host
#          mesh lane gains a USER-FRAGMENT pipeline variant: a user-provided
#          WGSL source (registered via nh3d_set_user_shader_3d, CPU-side only)
#          appends to a FIXED C-side prelude (the main pipeline's vs_mesh vertex
#          stage + the six-binding table VERBATIM - kUserShaderPrelude) and must
#          define @fragment fn fs_user(i: VsOut) -> @location(0) vec4f; the
#          opt-in knob (nh3d_use_user_shader_3d, DEFAULT OFF = byte-identical)
#          selects the variant at draw time with PRECEDENCE user > PBR >
#          cascade > PCF > binary (the user fragment REPLACES the stage entirely
#          - documented decision; the binding table gives users full access to
#          the VP uniforms / atlas / shadow map, so nothing is lost by
#          replacement). BIND-GROUP SHARING: the prelude's binding table IS the
#          main layout, so the user variant binds the BINARY variant's groups
#          (g_3d_bg / g_3d_bg1) directly - ZERO new capture sites (the
#          twelve-site resize rebuild list is UNTOUCHED; the user lane inherits
#          resize coverage through the shared groups) and zero new bind-group
#          lifecycle. CAP-BIT DECISION: NO new capability bit (round-101..109
#          precedent - same resource/usage SHAPE, lazy caller-driven liveness;
#          prerequisite bit0, the draw path).
#          PHASE-0 PROBE RECORD (the arc's core deliverable - standalone real-
#          Metal program BEFORE any shipping code, macOS arm64 / wgpu-native
#          v29.0.1, 21 modes each in its OWN process so aborts are observable
#          as exit 134 = SIGABRT; probe source: experiments/shader-demo/
#          probe_abort_trap.c). MECHANISM FINDING - v29 has TWO error paths:
#          PATH A (capturable, lib.rs:422 "wgpu uncaptured error"): routed
#          through the DEVICE's uncapturedErrorCallbackInfo slot (NOTE:
#          WGPUInstanceDescriptor carries NO error callback in the v29 headers
#          - the slot lives on WGPUDeviceDescriptor, installed at
#          wgpuAdapterRequestDevice time). WITHOUT a callback every Path-A
#          error panics a wgpu-native worker thread -> SIGABRT (the historical
#          abort trap REPRODUCED: invalid WGSL, missing entry point, bad vertex
#          stride, undersized bind group, queueWriteBuffer usage violation ALL
#          abort - exit 134 - without a callback). WITH a callback the callback
#          fires SYNCHRONOUSLY inside the failing call (verified by output
#          ordering) and the process SURVIVES (exit 0). PATH B (always fatal,
#          lib.rs:605 direct FFI panics): wgpuQueueSubmit and
#          wgpuBufferGetMappedRange-on-unmapped panic REGARDLESS of any
#          callback (use-badpipe/use-badbg/use-badmod all exit 134 even with
#          the callback installed - using a FAILED handle aborts at submit).
#          CRITICAL SURPRISE: with a callback installed, failed creations
#          return NON-NULL handles (invalid module, bad-stride pipeline,
#          undersized bind group all non-NULL) - NULL checks alone are NOT a
#          fail-closed signal. Releasing failed handles is probe-verified safe.
#          Error scopes (Push/PopErrorScope) also capture Path A but need
#          push/pop discipline + async pop polling - the device callback is
#          simpler and engine-global (chosen). BONUS PROBE: a shader declaring
#          ONLY binding 0 of a 6-entry layout renders cleanly end-to-end
#          (subset bindings legal - the ergonomic convention documented in
#          render3d_common.h). GATE PROBE: the counter-snapshot pattern works
#          (CB fires synchronously; delta catches every Path-A class; clean
#          creations leave the counter untouched).
#          FAILURE CONTRACT (evidence-based): (1) the three hosts install
#          nh3d_device_error_cb on their device descriptor (ENGINE-WIDE
#          robustness change beyond this arc's scope - Path-A aborts become
#          loud logged events engine-wide; guardrail-verified: the FULL suite
#          ran green with the callback active BEFORE any Phase-1 feature was
#          built, and leg 5a's default-mode silence is untouched - no Path-A
#          error fires in normal operation). (2) The user-shader lane gates
#          every creation call on the nh3d_error_gen() counter delta: any
#          Path-A error inside a creation window FAILS THE DRAW CLOSED (rc 1),
#          the handles (even non-NULL) are RELEASED and NEVER used, the
#          diagnostic is logged, the default lanes stay untouched. (3) Residual
#          Path-B classes (unmapped reads, submit-over-mapped, use-of-invalid-
#          handle) remain abort-by-design; the user-shader surface adds NO
#          map/submit operations and its draws reuse the proven pass shape, so
#          none is reachable from it. FLOOD-BOUNDING (lead guardrail): the
#          callback logs the first NH3D_ERR_LOG_FIRST (8) errors verbatim then
#          one summary line every NH3D_ERR_LOG_EVERY (64) further errors
#          (counter stays exact); the user lane LATCHES its first compile
#          failure (g_3d_user_failed - no per-frame retry churn, ONE diagnostic
#          per bad registration; a successful set_user_shader resets it). U2
#          pins the latch empirically via the FROZEN error counter.
#          SECTION U WITNESSES: U0 hygiene (shadow defaults + all-lit clear -
#          the Q0 pattern) + dedicated fronto-parallel quad scene (normal +Z
#          EXACTLY everywhere - the constant interpolant makes the normal-debug
#          oracle closed-form exact) + baseline frame. U1a CONSTANT-COLOR
#          oracle: fs_user returns vec4f(0.2,0.4,1.0,1.0) -> BGRA (255,102,51,
#          255) EXACTLY (all-integral UNORM bytes - no rounding ambiguity);
#          framediff vs baseline 1728 (additive, not inert). U1b NORMAL-INPUT
#          reach (the R110 vp[15] lesson applied to the user lane): fs_user
#          outputs vec4f(i.nrm,1.0) -> (255,0,0,255) EXACTLY; framediff vs the
#          constant frame 1152 (the normal channel is LIVE through the prelude's
#          vs_mesh + interpolants). U1c FULL-BINDING-TABLE access: fs_user
#          samples the shadow factor via textureSampleCompare(shadow_tex, csamp,
#          uv, 1.0 - biasu.bias) -> all-lit map reads LIT -> (255,255,255,255)
#          EXACTLY (bindings 3/4/5 provably reachable + BiasU read). U2
#          INVALID-SHADER behavior per the contract: invalid source REGISTERS
#          (rc 0 - CPU-side only), the enabled draw FAILS CLOSED (rc 1), the
#          error counter ADVANCES (diagnostic captured, process survived -
#          exactly 1 stderr log for the whole run), the scene target stays
#          BYTE-IDENTICAL (framediff=0 element-wise), the LATCH freezes the
#          counter on the second draw (no retry churn), and the default lane
#          redraws BYTE-IDENTICAL to the U0 baseline (framediff=0 - untouched).
#          U3 PRECEDENCE: PBR ON (distinctive material) + user ON -> the USER
#          bytes win (255,102,51,255) and differ from the PBR-only frame
#          (framediff=1727 - teeth); the re-registration over U1c's source also
#          witnesses SOURCE REPLACEMENT + LATCH RESET. U4 DETERMINISM: double-
#          run framediff=0. U5 NEUTRALITY: knob-off redraw BYTE-IDENTICAL to
#          the U0 baseline (framediff=0 - the default module never recompiled).
#          U6 REFUSALS: NULL/empty/over-cap (65537B)/enabled-outside-{0,1} ->
#          rc 1 with behavioral no-mutation (the last valid registration draws
#          the user bytes after every refusal, framediff=0 vs U3's frame).
#          First green run: ALL sections A-U green, exactly 1 captured
#          diagnostic. TEETH (mutation checks, fired + reverted during the
#          round): (A) the U1a oracle mutated to expect Lambert-white (255,
#          255,255,255) where the user constant color is provably present:
#          FAIL exit 1 at leg 3 ("MUTANT-A: U1a constant-color oracle EXACT"
#          fired on correct data); (B) the U2 no-mutation bound inverted
#          (== 0 -> != 0): FAIL exit 1 at leg 3 ("MUTANT-B: U2 refused draw
#          left the scene byte-identical..." fired on correct data). Both
#          reverted; the final run is green. DEFECTS FOUND AND FIXED THIS ROUND:
#          the failure LATCH flag was initially never SET inside
#          nh3d_user_ensure (the smoke test caught it: the "latched" draw
#          retried the compile - a SECOND stderr diagnostic proved the retry
#          churn the latch exists to prevent); fixed by setting g_3d_user_failed
#          on both gated failure paths; the frozen-counter assert above pins
#          the fix. PER-HOST WRAPPER FIELD AUDIT (R102 lesson, verified per
#          file NOT a mechanical copy): mac/linux nh3d_set_user_shader_3d /
#          nh3d_use_user_shader_3d fill h.width/h.height from NHCtx/LHCtx ow/oh
#          (cast u32); win from client_w/client_h (native u32, NO cast) - each
#          copied from ITS OWN file's round-107 material wrapper. Win/linux
#          status: pattern-verified against each file's own wrappers + context
#          struct; NOT compiled here (the mac leg is the primary verification
#          platform; win-offscreen readback gap + no linux toolchain on this
#          machine - the standing header note). The callback install follows
#          the same per-file pattern (host.m x2 sites: windowed + offscreen
#          init; host_linux.c x1; host_win.c x1).
#          ARC C MRT DEEPENING EXTENSION (MULTIPLE RENDER TARGETS - the
#          shader arc's documented gap item 3): section V runs LAST (R101-
#          R117 neutrality convention). The host mesh lane gains an OPT-IN
#          TWO-TARGET pipeline variant: ONE draw writes the scene color into
#          target 0 AND an auxiliary debug view into target 1. CONVENTIONS
#          (render3d_common.h's MRT section authoritative): target 0 = scene
#          BGRA8Unorm UNCHANGED (the MRT fragment stage REPLICATES fs_mesh's
#          shading verbatim - albedo + Lambert + shadow factor - so target 0's
#          content is byte-identical to the binary variant's output for the
#          same scene: the neutrality-within-MRT oracle); target 1 = the
#          module-owned auxiliary BGRA8Unorm (g_3d_mrt_aux, created lazily
#          from the init-fixed dimensions - the g_3d_depth lifecycle pattern;
#          content = the normal-debug view vec4f(i.nrm, 1.0), raw components,
#          UNORM clamping negatives - every witness uses non-negative axis
#          normals so the oracle bytes are exact). FORMAT CHOICE (BGRA8Unorm
#          over R32Float): house-format consistency; the existing copy/
#          readback machinery replicates 1:1 (4 bytes/px, 256-aligned bpr,
#          CopyDst|MapRead staging, the R99 submit->map->poll->copy->unmap
#          ordering) - ZERO new readback shapes; exact integral byte oracles
#          (the palette-probe precedent). Fragment entry "fs_mrt" (NH3D_MRT_
#          FS_ENTRY) in the naga v29-verified STRUCT-RETURN shape:
#          @fragment fn fs_mrt(i: VsOut) -> FragOut with FragOut { @location(0)
#          c0: vec4f, @location(1) c1: vec4f } - the comma-separated multi-
#          value return syntax is NOT implemented in naga v29 (Phase-0 probe
#          finding). Vertex stage + bindings: FIXED - the MRT source REUSES
#          kUserShaderPrelude VERBATIM (vs_mesh + the six-binding table; the
#          content is lane-agnostic despite the name - single source of truth
#          across the user + MRT lanes). Clear values: on clear_first=1 the
#          aux attachment clears to (0,0,0,1) (the cleared-background witness);
#          depth: the standing Depth32Float attachment UNCHANGED (probe-
#          verified coexisting with two color attachments).
#          PHASE-0 PROBE RECORD (wgpu-native v29.0.1, macOS arm64 / real
#          Metal; the throwaway probe preceded ALL shipping code - the house
#          probe-first discipline; each mode its own process): (1) WGSL SHAPE:
#          naga v29 REJECTS the comma-separated multi-value return ("expected
#          `{`, found `,`"); the STRUCT RETURN with @location fields validates
#          clean (module creation leaves the error counter untouched). (2)
#          PIPELINE/PASS SHAPE: targetCount=2 + colorAttachmentCount=2 + the
#          Depth32Float attachment ALL VALIDATE on real Metal; a dual
#          copyTextureToBuffer readback (BOTH targets in ONE encoder) returns
#          exact bytes (T0=(255,102,51,255), T1=(0,255,0,255)); the counter
#          stays clean across every creation window (the gate sanity). (3)
#          PER-ATTACHMENT BLEND STATE: each WGPUColorTargetState.blend applies
#          to EXACTLY its own attachment (additive on t0: clear 0.2 + write
#          0.2 = 0.4 -> byte 102 EXACT; none on t1: direct store 0.2 -> 51; a
#          leaked blend would give 153). The MRT variant ships NO blend state
#          (store-only, like every existing variant). (4) FORMAT FLEXIBILITY:
#          an R32Float target 1 validates + reads back exact f32 (0.5) - the
#          future scalar-view refinement is feasible (gap list). (5)
#          COMPOSITION EVIDENCE (the user-lane decision driver): a SINGLE-
#          output fragment against a 2-target pipeline validates CLEAN at
#          every stage in v29 (pipeline/draw/submit/poll - wgpu does NOT
#          validate the output count), and the readback shows target 0
#          receiving the fragment output while target 1 holds ONLY the clear
#          value (0,0,0,255) - composition is technically possible but yields
#          a MEANINGLESS auxiliary view and relies on undocumented leniency -
#          REJECTED in favor of the fixed-convention decision. (6) BIND-GROUP
#          REQUIREMENT: wgpu requires the layout-declared bind group bound at
#          draw time even for subset-binding shaders ("expects a BindGroup to
#          be set at index 0" - a capturable Finish-time error, then a Path-B
#          submit panic if used anyway); the MRT lane binds the SHARED groups
#          (g_3d_bg / g_3d_bg1) like every main-pipeline variant, so this is
#          moot for it. (7) DUAL-PATH MECHANISM RE-CONFIRMED (the R117 Phase-0
#          finding held): Path-A validation errors fire the device callback
#          SYNCHRONOUSLY inside the failing call (capturable; e.g. at
#          wgpuCommandEncoderFinish) and failed creations return NON-NULL
#          handles; Path-B panics (wgpuQueueSubmit) abort regardless of any
#          callback.
#          PRECEDENCE (documented decision): MRT > USER > PBR > cascade > PCF >
#          binary. When the MRT knob is ON, the MRT variant supersedes ALL
#          other fragment variants AND changes the pass shape (two color
#          attachments); the user/PBR/cascade/PCF knobs are IGNORED for main-
#          mesh draws while MRT is ON (the established knob-exclusion pattern:
#          "While PBR is ON the PCF knob is ignored"). Rationale: (a) the user
#          WGSL contract is SINGLE-output - composing it with MRT would rely on
#          wgpu's undocumented output-count leniency and yield a meaningless
#          (clear-valued) auxiliary view (probe finding 5); (b) fixed
#          conventions are the house core - MRT needs a deterministic built-in
#          stage that writes BOTH outputs; (c) target 0 replicates fs_mesh
#          byte-exactly, so the MRT frame's scene channel stays comparable to
#          every non-MRT frame. Both knobs may sit ON simultaneously (MRT wins)
#          - no refusal needed, no hidden interaction.
#          FAILURE CONTRACT (inherited from Arc C verbatim): the MRT aux-
#          texture/module/pipeline creation windows are EACH wrapped in the
#          error-counter gate (nh3d_error_gen snapshot around the call): ANY
#          Path-A error inside a window FAILS THE DRAW CLOSED (rc 1), the
#          handles (even non-NULL) are RELEASED and NEVER used, the diagnostic
#          is logged, the default lanes untouched. The lane LATCHES its first
#          creation failure (g_3d_mrt_failed - no per-frame retry churn); an
#          OFF->ON knob transition clears the latch (the recovery path - a
#          failed ensure never stored a pipeline, so there is nothing to
#          release). Residual Path-B classes remain abort-by-design and
#          unreachable from this lane (no map/submit operations of its own
#          beyond the proven readback ordering; draws reuse the proven pass
#          shape). CAP-BIT DECISION: NO new capability bit (round-101..109
#          precedent - no new resource/usage SHAPE on any pre-existing
#          resource; the aux texture is a NEW module-owned resource created
#          lazily, failing closed within the draw). Prerequisite: cap bit0.
#          RESIZE: the aux view is a render-pass ATTACHMENT read fresh per
#          pass - never captured in a bind group - so the round-104 twelve-site
#          resize rebuild list is UNTOUCHED and the MRT lane adds ZERO new
#          capture sites (like the user lane). The aux texture follows the
#          g_3d_depth lifecycle (created once from the init-fixed dimensions;
#          runtime-resize support is a gap-list refinement).
#          SECTION V WITNESSES: V0 PRE-LANE refusal (readback BEFORE the first
#          MRT draw returns 0 - the aux texture is NULL, the U2-precedent
#          fail-closed form; sections A-U never enable MRT, so the lane is
#          genuinely not live at V's start) + hygiene. V1 MRT-ON draw: target
#          0 via composite == the U0 baseline BYTE-IDENTICAL (framediff=0
#          element-wise - neutrality-within-MRT, the fs_mesh replication
#          proven); aux readback: center pixel EXACT (255,0,0,255) [quad
#          normal (0,0,1) -> vec4f(0,0,1,1) -> BGRA] + cleared-background
#          corner EXACT (0,0,0,255) + the error counter UNCHANGED across the
#          whole creation+draw window (the clean-lane gate sanity - no Path-A
#          error fires in normal operation). V2 DUAL-READBACK INDEPENDENCE:
#          the aux frame DIFFERS from the scene frame (framediff>0 - the aux
#          is a distinct texture, not an alias; teeth) + the aux double-read
#          is identity (framediff=0 - readback stability). V3 PRECEDENCE: user
#          ON (constant shader re-registered) + PBR ON (distinctive material)
#          + MRT ON -> the MRT variant WINS: frame == the U0 baseline
#          (framediff=0) and DIFFERS from U3's user-wins frame (framediff>0 -
#          teeth); the aux keeps the normal-debug content (the user constant
#          color appears nowhere). V4 DETERMINISM: double-run framediff=0 on
#          BOTH targets. V5 NEUTRALITY: knob-off redraw == the U0 baseline
#          (framediff=0 - the MRT variant exists but the default path is
#          untouched). V6 REFUSALS: enabled outside {0,1} -> rc 1; readback
#          NULL out / max_bytes=0 -> 0; behavioral no-mutation (the post-
#          refusal MRT draw still renders the oracle frame). First green run:
#          ALL sections A-V green, exactly 1 captured diagnostic (the U2
#          invalid-shader compile - the MRT lane adds ZERO diagnostics: its
#          creation windows are clean by construction). TEETH (mutation
#          checks, fired + reverted during the round - recorded in the arc
#          report): see the MRT teeth records below. PER-HOST WRAPPER FIELD
#          AUDIT (R102 lesson, verified per file NOT a mechanical copy): mac/
#          linux nh3d_use_mrt_3d / nh3d_mrt_readback_3d fill h.width/h.height
#          from NHCtx/LHCtx ow/oh (cast u32); win from client_w/client_h
#          (native u32, NO cast) - each copied from ITS OWN file's Arc C
#          user-shader wrapper. Win/linux status: pattern-verified against
#          each file's own wrappers + context struct; NOT compiled here (the
#          mac leg is the primary verification platform; win-offscreen
#          readback gap + no linux toolchain on this machine - the standing
#          header note). No new device-callback install sites (the MRT lane
#          rides the R117 engine-wide callback). package.blood ffi.symbols
#          allowlist extended with nh3d_use_mrt_3d + nh3d_mrt_readback_3d
#          (the R104 lesson). Demo consumer: experiments/mrt-demo +
#          scripts/mrt-demo-check.sh (palette probes, neutrality framediff=0,
#          precedence, determinism, invalid-knob refusal, BMP byte-identity).
#          ROUND (Arc C compute deepening): the shader arc's documented gap item
#          4 closed ("compute pipelines (out of scope)" -> in scope): the
#          engine's FIRST GPU-COMPUTE lane. MVP scope per the arc's staging
#          authority: ONE fixed-convention compute kernel (a per-element
#          transform out[i] = in[i]*2+1), ONE dispatch, buffer readback - enough
#          to prove the module -> pipeline -> storage-buffer -> bind-group ->
#          dispatch -> readback path and enable one witnessed capability. The
#          lane lives in render3d_common.c/h's compute section (module-owned
#          compute module + pipeline, lazy ensure, counter-gated creation
#          windows, latch on failure - the R117/R125 contract inherited
#          verbatim); storage buffers + the R99 submit->map->poll->copy->unmap
#          readback ordering; the nh3d_compute_transform entry. ADDITIVE: no
#          existing symbol/signature changes; the compute module is NEVER
#          compiled unless a compute entry is first called (the round-103
#          variant-isolation precedent taken further - the lane has NO draw-path
#          interaction, so neutrality is by laziness, not a knob).
#          PHASE-0 PROBE RECORD (wgpu-native v29.0.1.1, macOS arm64 / real
#          Metal; the throwaway probe preceded ALL shipping code - the house
#          probe-first discipline; each error mode its own process because
#          Path-B aborts kill the process):
#          (0) SUPPORT VERDICT: compute is FULLY SUPPORTED end-to-end on this
#          wgpu-native/Metal build. The happy path (module -> bind group layout
#          -> pipeline layout -> compute pipeline -> Storage|CopySrc|CopyDst
#          buffers -> queueWriteBuffer -> stable bind group -> BeginComputePass
#          -> SetPipeline -> SetBindGroup -> DispatchWorkgroups -> End ->
#          CopyBufferToBuffer -> Finish -> submit -> MapAsync -> DevicePoll(wait)
#          -> GetMappedRange -> copy -> Unmap) validates CLEAN with the error
#          counter UNCHANGED across every creation window, and the readback
#          oracle matches EXACTLY (out[i] == in[i]*2+1 for every element).
#          (1) WGSL SHAPE (naga v29 verdicts): @compute + @workgroup_size(N)
#          accepted for N = 1/64/256; @builtin(global_invocation_id) accepted;
#          arrayLength accepted; var<storage, read_write> arrays (f32 AND vec4f)
#          accepted; struct-return helper functions accepted; a struct{count:u32}
#          uniform bound to a 16-byte buffer accepted (the production count
#          shape). WRITING to a var<storage, read> binding is REJECTED at module
#          time (correct WGSL), and - the load-bearing finding - a `read`
#          (LOAD-only) storage binding does NOT match wgpu v29's bind-group-
#          layout default access (LOAD|STORE): pipeline validation matches
#          STRICTLY ("Storage { access: LOAD } doesn't match ... LOAD | STORE").
#          The engine standardizes ALL compute storage bindings as read_write
#          (read-only semantics by convention). Probe-verified: rw+rw validates
#          CLEAN; a single-binding shader against a two-binding layout also
#          validates CLEAN (binding-subset leniency holds at pipeline creation).
#          (2) ERROR BEHAVIOR MATRIX (device callback installed): EVERY
#          validation class is PATH-A CAPTURABLE at its FIRST detection point -
#          the callback fires SYNCHRONOUSLY inside the failing call, the counter
#          increments, the failed handle comes back NON-NULL (the R117 finding
#          re-confirmed: NULL checks insufficient): invalid WGSL (parse) ->
#          CreateShaderModule; @workgroup_size(0) (out of range) ->
#          CreateShaderModule; missing entry point -> CreateComputePipeline;
#          layout/shader storage-access mismatch -> CreateComputePipeline;
#          bind-group type mismatch -> CreateComputePipeline (+ Finish); buffer
#          missing Storage usage -> CreateBindGroup (+ Finish). USING a failed
#          handle at wgpuQueueSubmit is PATH-B FATAL regardless of the callback
#          (both the bind-group-mismatch and missing-usage probes aborted at
#          submit after being caught earlier) - the release-and-never-use
#          contract is load-bearing for compute. dispatchWorkgroups(0,0,0) is a
#          VALID NO-OP (the engine guards zero counts as a logic refusal).
#          (3) READBACK STAGING: a Storage buffer CANNOT be mapped directly
#          (wgpu rejects MapAsync without MAP_READ, then GetMappedRange aborts -
#          Path B). A DEDICATED CopyDst|MapRead staging buffer (the
#          CopyBufferToBuffer target) is REQUIRED - the R99 texture-readback
#          pattern transfers 1:1 to compute.
#          (4) COUNT PASSING (design decision): the kernel learns n from a
#          struct{count:u32} UNIFORM (binding 2), NOT arrayLength (which returns
#          the FULL bound size). The bind group is STABLE (created once at the
#          cap size - the house stable-resource pattern); per dispatch the engine
#          writes n into the uniform in place + the kernel guards gid.x >=
#          params.count. Probe-verified GREEN end-to-end (n=100, not a workgroup
#          multiple - the guard exercised) with an exact oracle. The alternative
#          (per-call bind group sized n*4) also probed GREEN but was rejected (a
#          per-call bind group would become a per-frame allocation for future
#          particle compute).
#          (5) LIMITS (real Metal via v29, wgpuDeviceGetLimits):
#          maxComputeWorkgroupSize X/Y/Z = 256/256/64; maxComputeInvocationsPer
#          Workgroup = 256; maxComputeWorkgroupsPerDimension = 65535;
#          maxStorageBufferBindingSize = 134217728 (128 MiB). The fixed kernel's
#          workgroup size (64) sits well inside; NH3D_COMPUTE_MAX_ELEMS (65536)
#          bounds the dispatch count (ceil/64 = 1024 workgroups) far inside the
#          per-dimension limit.
#          FAILURE CONTRACT (R117/R125 inherited verbatim): the compute module /
#          pipeline / bind-group creation windows are EACH wrapped in the error-
#          counter gate: ANY Path-A error inside a window FAILS THE CALL CLOSED
#          (rc 1), the handles (even non-NULL) are RELEASED and NEVER used, the
#          diagnostic is logged, the render lanes untouched. The lane LATCHES its
#          first creation failure (g_3d_cmp_failed - no per-call retry churn);
#          there is no knob to reset it (create-once-use-many; a latched lane
#          stays closed for the process - documented deviation from the MRT
#          OFF->ON latch-reset, which exists only because MRT has a knob).
#          Layout/pipeline-layout/buffer creations are CPU-side descriptor
#          validation (fixed valid entries): a NULL return is a device-loss class
#          failure, checked without a gate but still LATCHED. Residual Path-B
#          classes remain abort-by-design and unreachable from this lane.
#          CAP-BIT DECISION: NO new capability bit AND NO new device-callback
#          install site (the lane rides the R117 engine-wide callback). It adds
#          no new resource/usage SHAPE on any pre-existing resource (its buffers/
#          pipeline are NEW module-owned resources created lazily, failing closed
#          within the call). PREREQUISITE: an initialized host (device + queue)
#          ONLY - the lane is INDEPENDENT of the render-lane resources (no
#          atlas/scene/depth dependency; no cap bit), which is what makes it
#          reusable for off-render compute (particles / image processing /
#          reduction) later. NEUTRALITY IS ABSOLUTE (by laziness): the compute
#          module/pipeline/buffers are NEVER created unless a compute entry is
#          first called; consumers that never call these entries are
#          byte-identical by construction (sections A-V never call a compute
#          entry, so their baselines stay byte-identical - pinned below).
#          SECTION W WITNESSES: W0 hygiene (error-counter baseline; the render
#          lanes untouched by the compute section's arrival). W1 first compute
#          (the lazy gated creation happens HERE): the oracle is EXACT
#          element-wise (out[i] == 2*in[i]+1 for every i; n=200 is NOT a
#          workgroup multiple -> the count guard is exercised) AND the error
#          counter is UNCHANGED across the whole creation+dispatch window (the
#          clean-lane gate sanity). W2 determinism (double-run byte-identity,
#          diff=0). W3 distinct input -> distinct output + its own closed-form
#          oracle (changed=200, mismatches=0 - the kernel computes, not copies -
#          teeth). W4 refusal battery (NULL host/in/out, n=0, n>cap -> rc 1 with
#          the counter unchanged). W5 NEUTRALITY: render frame A, run compute
#          twice, render frame B - A == B BYTE-IDENTICAL (framediff=0; the render
#          lane's own determinism was pinned by V4, so a divergence indicts the
#          compute lane) + a non-vacuity sanity (frame A's center carries quad
#          content, not the clear color). W6 terminal hygiene (the final error
#          counter STILL equals the W0 baseline - the WHOLE compute section fired
#          ZERO Path-A errors on the clean path). First green run: ALL sections
#          A-W green, exactly 1 captured diagnostic (the U2 invalid-shader
#          compile - the compute lane adds ZERO diagnostics: its creation windows
#          are clean by construction). TEETH (mutation checks, fired + reverted
#          during the round - recorded in the arc report): see the compute teeth
#          records below. PER-HOST WRAPPER FIELD AUDIT (R102 lesson, verified per
#          file NOT a mechanical copy): mac/linux nh3d_compute_transform_3d fill
#          h.width/h.height from NHCtx/LHCtx ow/oh (cast u32); win from
#          client_w/client_h (native u32, NO cast) - each copied from ITS OWN
#          file's Arc C MRT wrapper. Win/linux status: pattern-verified against
#          each file's own wrappers + context struct; NOT compiled here (the mac
#          leg is the primary verification platform; win-offscreen readback gap
#          + no linux toolchain on this machine - the standing header note). No
#          new device-callback install sites. package.blood ffi.symbols allowlist
#          extended with nh3d_compute_transform_3d (the R104 lesson). Demo
#          consumer: experiments/compute-demo + scripts/compute-demo-check.sh
#          (exact f32 oracles, count-contract tail witness, determinism,
#          distinct-input, invalid-input refusal, raw LE-f32 artifact byte-
#          identity).
#          COMPUTE TEETH RECORDS (mutate-fire-revert; each FIRED the witness,
#          then reverted to green - the falsification-as-deliverable discipline):
#          (A) kernel-formula corruption - kComputeTransformWgsl's "output[i] =
#          input[i] * 2.0 + 1.0" mutated to "* 2.0 + 2.0". FIRED TWICE: (i) the
#          standalone smoke harness (links render3d_common.o, pins the IDENTICAL
#          out[i]==2*in[i]+1 oracle as W1) -> oracle[0] 4.0 != 3.0, RED; (ii)
#          THIS script's W section -> "W1 oracle mismatches=200" + "FAIL: W1
#          oracle EXACT" + "FAIL: W1 probe oracles" + "FAIL: W3 distinct oracle"
#          = 3 failure(s), exit 1 (W2 determinism + W5 neutrality stayed green -
#          the mutation is deterministic + render-neutral, so the ORACLE is the
#          load-bearing witness). Reverted -> green.
#          (B) dispatch-workgroup corruption - nh3d_compute_transform's ceil-
#          form wg=(n+63)/64 mutated to the floor form n/64 (under-dispatch:
#          n=100 -> 1 workgroup=64 threads instead of 2). FIRED via the smoke
#          harness -> the under-dispatched tail [64,100) stayed untransformed
#          (driver zero-fill: oracle[64] 0.0 != 131.0) + "distinct-input
#          changed=64 (expect 100)", RED. Reverted -> green.
#          (C) counter-gate load-bearing (the MRT teeth-B precedent, compute
#          form) - TWO coordinated mutations: the pipeline entry point swapped
#          to a missing name ("cs_broken_entry") AND the pipeline creation's
#          counter gate dropped ("if (pipe == NULL || gen!=gen1)" -> "if (pipe
#          == NULL)"). FIRED: v29 returned a NON-NULL invalid pipeline (the R117
#          finding), the ungated lane stored + used it -> wgpuQueueSubmit Path-B
#          panic -> SIGABRT (exit 134, "ComputePipeline ... is invalid"). The
#          COMPLEMENT half (bad entry, gate KEPT) -> graceful fail-closed:
#          "first-call rc=1 gen_delta=1", NO abort (exit 1) - the gate both
#          prevents the fatal abort AND fails closed with the diagnostic logged.
#          Both mutations fully reverted -> green. This is the strongest compute
#          teeth: it proves the R117 counter-gate is load-bearing for the
#          compute lane exactly as it is for the render lanes.
#          ROUND-X EXTENSION (Arc C deepening part 2 - compute+render interop):
#          the compute arc's gap-list items 1+3 opened ("multiple dispatches/
#          frame" + "compute+render interop (compute output -> render target/
#          texture)"): the R126 compute lane's output CONSUMED by the render
#          lane, witnessed end-to-end. SECTION X runs LAST (R101-R117 neutrality
#          convention). The P0 probe (throwaway, preceded ALL shipping code)
#          REJECTED the direct storage-texture path on naga v29 (all three WGSL
#          declaration forms failed at CreateShaderModule - parse error for the
#          texture_store qualifier, type-flag validation failure for the
#          read_write form; each Path-A capturable with a NON-NULL handle) and
#          VERIFIED the shipped bridge architecture: compute storage buffer ->
#          CopyBufferToTexture (a PURE BYTE COPY - the texture-content readback
#          matched the source f32 bits element-wise EXACT) -> module-owned
#          BGRA8Unorm modulation texture -> dedicated full-screen render
#          pipeline sampling it, BOTH orderings (same-encoder with wgpu's
#          automatic barriers AND cross-submit via queue ordering) rendering the
#          CPU oracle EXACT on every pixel (4096/4096, maxdiff 0 - the UNORM
#          round-trip is exact on this stack, so the pixel oracle needs NO
#          tolerance); TWO dispatches in ONE compute pass BOTH execute (the
#          first dispatch's output verified element-wise). The interop error
#          matrix (one process per mode - Path-B aborts kill it): texture
#          missing TEXTURE_BINDING in a render bind group -> CreateBindGroup
#          fires (+1, non-NULL); CopyBufferToTexture into a texture missing
#          COPY_DST / with a non-multiple-of-256 bytesPerRow / with a source
#          missing COPY_SRC -> CommandEncoderFinish fires (+1, non-NULL - the
#          copy CALL itself stays clean, which is why the production encode
#          window wraps encode+finish); using a caught-failed handle at submit
#          -> Path-B panic + abort (release-and-never-use load-bearing).
#          SECTION X WITNESSES: X0 hygiene (error-counter baseline; gi
#          passthrough re-asserted). X1 PRE-LANE refusals (U2 precedent): the
#          view render BEFORE any bridge call refuses closed (rc 1, counter
#          unchanged - it never samples undefined content) + NULL-host +
#          clear_first-out-of-domain forms. X2 first interop (the lazy gated
#          creations happen HERE - modulation texture + view lane): n=65536
#          (full texture coverage -> every pixel deterministic); the FULL-FRAME
#          oracle is element-wise EXACT (pixel (px,py) <-> texel (4px+2, 4py+2)
#          <-> out[ti]=2*ti+1's LE f32 bits as BGRA bytes, A=255 forced - the
#          orientation convention the vertex stage's v-flip makes direct; probes
#          (0,0)=(0,160,128,255), (32,32)=(128,130,130,255), (63,63)=(128,254,
#          254,255)) + non-vacuity + the counter UNCHANGED across creation +
#          dispatch + copy (gate sanity). X3 determinism (double-run framediff=
#          0). X4 distinct input -> distinct frame + closed-form oracle
#          (changed=4096, mismatches=0 - teeth). X5 MULTIPLE DISPATCHES PER
#          FRAME (gap item 1 at entry level): TWO bridge calls in ONE frame, ONE
#          view render - the LATER dispatch wins via queue ordering (changed-vs-
#          X4=4096, winbig-oracle mismatches=0). X6 PARTIAL-UPDATE CONTAINMENT
#          (the copy-geometry teeth): n=1540 = rows_full 6 + rem 4 - the TWO-BOX
#          copy path with a PIXEL-VISIBLE remainder (probed ti=1538 at (0,1)):
#          changed=65 / unchanged=4031 pinned element-wise (a wrong row count OR
#          a missing remainder box fires the oracle). X7 refusal battery (NULL
#          host/in, n=0, n>cap -> rc 1, counter unchanged). X8 NEUTRALITY (the
#          W5 shape): mesh frame A, interop ops, mesh frame B - A == B
#          BYTE-IDENTICAL (framediff=0) + non-vacuity. X9 terminal hygiene (the
#          final error counter STILL equals the X0 baseline - the WHOLE interop
#          section fired ZERO Path-A errors on the clean path). First green run:
#          ALL sections A-X green, exactly 1 captured diagnostic (the U2 invalid-
#          shader compile - the interop lane adds ZERO diagnostics: its creation
#          windows are clean by construction). All pre-existing baselines
#          BYTE-IDENTICAL (leg-3 caps=15 red=784 blue=1332; leg-4 near=221
#          far=241; leg-5 texels=52962 pcf-inter=14 fog-shift=345; leg-6 pbr-
#          dmax=441 inf=3 casc-r0=r1=37455 diff=52962 ml-s0=52962 s1=5760
#          stable=yes). PER-HOST WRAPPER FIELD AUDIT (R102 lesson, verified per
#          file NOT a mechanical copy): mac/linux nh3d_compute_to_texture_3d /
#          nh3d_compute_view_render_3d fill h.width/h.height from NHCtx/LHCtx
#          ow/oh (cast u32); win from client_w/client_h (native u32, NO cast) -
#          each copied from ITS OWN file's Arc C compute wrapper. Win/linux
#          status: pattern-verified against each file's own wrappers + context
#          struct; NOT compiled here (the standing header note). No new device-
#          callback install sites. package.blood ffi.symbols allowlist extended
#          with nh3d_compute_to_texture_3d + nh3d_compute_view_render_3d (the
#          R104 lesson). Demo consumer: experiments/compute-demo + scripts/
#          compute-demo-check.sh (interop section: pre-lane refusal, full-frame
#          exact oracle, determinism artifact byte-identity, distinct-input,
#          multi-dispatch, partial containment, refusal battery). DEFECT FOUND
#          DURING THE ROUND (mechanism + repro, fixed before staging): the view
#          lane's nearest sampler was first built with a bare compound-literal
#          descriptor - the zeroed enum sentinels made it an INVALID sampler
#          that only surfaced at CreateBindGroup ("Sampler with '' label is
#          invalid"); the gated bind-group window caught it + failed closed +
#          latched (the R117 contract proving its worth on real code), and the
#          smoke test reproduced it deterministically. Fixed to the house
#          WGPU_SAMPLER_DESCRIPTOR_INIT form (the dsample-lane pattern).
#          ROUND-X EXTENSION (Arc C deepening part 3 - stateful particle
#          integrator + consumer): the compute arc's gap-list item 1 (the P2
#          stretch) closed: the engine's first STATEFUL GPU-COMPUTE lane -
#          position/velocity state PERSISTS in module-owned storage buffers
#          across dispatches (semi-implicit Euler + reflect-at-bounds guard),
#          advanced one frame per call and CONSUMED by the render lane through
#          the proven R127 interop path (a dedicated particle-view pipeline
#          draws box-test distance-field dots from the bridged positions).
#          SECTION Y runs LAST (R101-R117 neutrality convention). The P0 probe
#          (throwaway, preceded ALL shipping code; each error mode its own
#          process) established on real Metal / vendored wgpu-native v29:
#          READ-MODIFY-WRITE on a storage buffer validates CLEANLY and
#          consecutive dispatches across submits SEE the prior dispatch's
#          writes (queue ordering) - the feedback loop trips NO validation; TWO
#          kernel shapes probed GREEN (shape A: one interleaved [x,y,vx,vy]
#          state buffer RMW; shape B: separate planar pos/vel buffers, both
#          RMW - SELECTED: 2x capacity at the 65536-f32 cap (32768 vs 16384
#          particles, verified end-to-end at the full cap) + it mirrors the R126
#          three-binding table + separates the render payload (pos) from the
#          velocity state); the over-capacity dispatch class is SILENT GPU-side
#          (a 1024-workgroup dispatch against a 16-particle buffer survived
#          submit+poll with the counter UNCHANGED - the OOB accesses are UB,
#          NOT a Path-A class - so the C-side count guard is LOAD-BEARING);
#          the wrong-binding-layout class fires at CreateComputePipeline
#          (+1, NON-NULL handle - the R117/R126 finding re-confirmed);
#          dispatch(0,0,0) is a valid no-op (re-confirmed); f32->u32 conversion
#          is TRUNCATION (u32(2.7)=2, u32(2.8)=2) so the byte->f32
#          reconstruction uses the +0.5 form (exact for all 256 byte values,
#          robust under the R127 round-trip band); and the FULL particle-view
#          pipeline (full-screen triangle + per-particle reconstruction +
#          dynamic uniform-count loop + BOX dot test - abs+compare only, no
#          sqrt/FMA exposure) rendered 8/8 dots at the predicted pixels with
#          the box-test oracle EXACT (omitted=0 extra=0) on static AND moved
#          frames (motion witness px 6 -> 57), counter clean throughout.
#          SECTION Y WITNESSES: Y0 hygiene (error-counter baseline; gi
#          passthrough re-asserted). Y1 PRE-LANE refusals (U2 forms): step/
#          bridge/readback/view BEFORE the seed refuse closed (rc 1 / 0-count,
#          counter unchanged - they never integrate or sample undefined state) +
#          NULL-host core forms + the parameter battery (dt=0/<0, bounds=0/<0,
#          NaN dt/gx/gy/bounds, n=0, n>cap, clear_first out of domain). Y2
#          first seed + step + readback (the lazy gated creations happen HERE):
#          the CPU mirror (op-for-op: v += a*dt THEN p += v*dt, reflect guard;
#          DYADIC-EXACT schedule - every product exactly representable, zero
#          FMA exposure) matches EXACTLY element-wise ([pos|vel] layout) +
#          probe witnesses (x=0.5/64, y=20.5/64, vy=0.375) + counter UNCHANGED
#          across creation + dispatch (gate sanity). Y3 MULTI-FRAME
#          STATEFULNESS + motion: step to frame 4 (the bounce frames - row 2 at
#          frame 3, rows 0/1 at frame 4), the mirror matches at EVERY frame (the
#          feedback loop) AND the frame-4 state differs from frame-0 on the
#          y+vy lanes (motion=260 = 2*YN - a stateless kernel fails this). Y4
#          CONTAINMENT: frames 5-8 keep every position within [0,bounds]
#          (violations=0) + the mirror stays EXACT. Y5 determinism (re-seed +
#          re-run -> diff=0). Y6 particle bridge + particle view + the EXACT
#          box-test pixel oracle (two-box geometry: K=260 = ONE full row + 4
#          remainder pixels - particles 128/129 land in the remainder box; lit
#          census 393 = 192+192+9 measured-then-pinned; per-pixel white/black
#          match, NO tolerance). Y6b PIXEL MOTION (frame 3 differs from frame-0:
#          changed=780 pixels = 393+387 disjoint bands - teeth) + its own
#          oracle. Y7 NEUTRALITY (the W5/X8 shape): mesh frame A, particle ops,
#          mesh frame B - A == B BYTE-IDENTICAL (framediff=0) + non-vacuity. Y8
#          terminal hygiene (the counter still at the Y0 baseline). First green
#          run: ALL sections A-Y green, exactly 1 captured diagnostic (the U2
#          invalid-shader compile - the particle lane adds ZERO diagnostics: its
#          creation windows are clean by construction). All pre-existing
#          baselines BYTE-IDENTICAL (leg-3 caps=15 red=784 blue=1332; leg-4
#          near=221 far=241; leg-5 texels=52962 pcf-inter=14 fog-shift=345;
#          leg-6 pbr-dmax=441 inf=3 casc-r0=r1=37455 diff=52962 ml-s0=52962
#          s1=5760 stable=yes). PER-HOST WRAPPER FIELD AUDIT (R102 lesson,
#          verified per file NOT a mechanical copy): mac/linux
#          nh3d_compute_particles_*_3d fill h.width/h.height from NHCtx/LHCtx
#          ow/oh (cast u32); win from client_w/client_h (native u32, NO cast) -
#          each copied from ITS OWN file's Arc C compute wrapper. Win/linux
#          status: pattern-verified against each file's own wrappers + context
#          struct; NOT compiled here (the standing header note). No new device-
#          callback install sites. package.blood ffi.symbols allowlist extended
#          with the five nh3d_compute_particles_*_3d symbols (the R104 lesson).
#          Demo consumer: experiments/compute-demo + scripts/compute-demo-check.
#          sh (particle section: pre-lane refusals, frame-0 box-test oracle +
#          probes, multi-frame mirror + motion=48, pixel-motion changed=432
#          bytes, containment-through-bounce + final y=0.125, determinism, BOTH
#          particle artifacts byte-identical across runs, invalid-input battery).
#          PARTICLE TEETH RECORDS (mutate-fire-revert; each FIRED the witness,
#          then reverted to green - see the arc report): (A) integrator
#          corruption (drop the velocity term) -> Y2/Y3 oracle fires; (B)
#          counter-gate load-bearing (bad entry point + dropped gate -> SIGABRT
#          at submit; gate kept -> graceful fail-closed) - the R125/R126/R127
#          precedent re-proven for the particle lane.
#          ROUND 130 EXTENSION (Arc C deepening part 4 - the tiled particle field
#          pass + indirect dispatch): section Z runs LAST (R101-R128 neutrality
#          convention). The R128 box-test view's O(count)-texture-loads-PER-
#          FRAGMENT cost (witness-scale only; measured ~27.8 ms/frame at the
#          FULL 32768 cap on a 64x64 frame, linear in fragments x count) is
#          replaced by a COVERAGE FIELD PASS: a second compute stage (one thread
#          per texel of the FIXED 256x256 field, reading the particle state
#          buffer directly) writes a per-texel binary coverage flag; the proven
#          CopyBufferToTexture bridge carries it to a DEDICATED coverage texture;
#          the view samples ONCE PER FRAGMENT - O(1) regardless of population.
#          The indirect-dispatch mechanism (DispatchWorkgroupsIndirect - GPU-
#          driven counts / LOD) lands as the step entry's twin (args buffer
#          COPY_DST|INDIRECT rewritten from the seeded count on every call; the
#          kernel is the R128 integrator VERBATIM). Z witnesses: Z1 refusal
#          battery (NULL-host cores, parameter battery, clear_first domain,
#          cover-view-before-cover U2 form); Z2 seed + cover + cover-view + the
#          EXACT coverage pixel oracle (nearest-sampling texel mapping tx =
#          floor((bx+0.5)*256/W) - probe-proven against the GPU's nearest
#          sampling) + lit census + gate sanity; Z3 PIXEL MOTION through the
#          coverage path (frame differs + frame-3 mirror oracle); Z4 the
#          PRODUCTION-SCALE witness (1024 particles, 32x32 grid, same element-
#          wise oracle); Z5 INDIRECT EQUIVALENCE (4 step_indirect frames vs the
#          CPU mirror EXACT + a regular-step TWIN byte-identical, diff=0); Z6
#          NEUTRALITY (mesh frame A, part-4 ops, mesh frame B - framediff=0);
#          Z7 terminal hygiene. The PRE-LANE U2 refusals (cover / step-indirect
#          BEFORE any seed) need a FRESH process (section Y leaves the lane
#          LIVE): the harness gains a THIRD "zpre" invocation pinning them
#          (rc 1 + counter unchanged). The P0 probe record (the indirect-
#          dispatch SUPPORT verdict + error matrix - over-limit args are a
#          SILENT no-op, missing-CopyDst is a capturable Path-A at write, over-
#          dispatch within limits is guard-inert; the three tiled-shape verdicts
#          - instanced quads FEASIBLE but feature-gated behind the native-only
#          VertexWritableStorage, the coverage field pass SELECTED, screen-space
#          tiling rejected-by-design; the measured capacity-scaling curves) lives
#          in render3d_common.h's part-4 section. Demo consumer:
#          experiments/compute-demo + scripts/compute-demo-check.sh (part-4
#          section: production-scale cover witness, indirect equivalence,
#          artifacts byte-identical across runs).
#          ROUND-130 EXTENSION (Arc C deepening part 5 - GPU SKINNING CONSUMER):
#          section SK runs LAST (R101-R129 neutrality convention). The R125
#          import-arc skinning bakes bone matrices and blends vertices on the
#          CPU (O(verts x joints) per frame); section SK witnesses the GPU-
#          compute replacement end-to-end: a palette kernel (poses*invbind ->
#          bone-matrix palette, mat4x4 storage arrays) + a vertex-skin kernel
#          (LBS blend over the stride-8-f32 attribute stream) run as TWO compute
#          passes in ONE submit, and the skinned vertices are CONSUMED through
#          the mesh lane's stride-32 vertex layout via a Storage|VERTEX buffer
#          bound as a vertex buffer + DrawIndexed (zero readback, zero host-side
#          blending per frame - the performance path for large skinned crowds).
#          The witness: a two-bone chain deforming a quad strip ANIMATED ACROSS
#          FRAMES on the dyadic-exact schedule (identity / T(0.5,0.25,0) /
#          Ry(90-deg) - {0,+-1} and power-of-two entries keep every product/sum
#          exact, so the CPU mirror oracle is BIT-EXACT, zero FMA exposure).
#          SECTION SK WITNESSES: SK0 hygiene (error-counter baseline; gi
#          passthrough re-asserted). SK1 refusals (NULL-host core forms; the
#          pre-setup U2 forms - render/pose/readback BEFORE any successful
#          setup; the setup parameter battery incl. the LOAD-BEARING OOB-index
#          guard) with the counter unchanged. SK2 setup + pose F0 + the readback
#          EXACT oracle ([palette | skinned verts] vs the CPU mirror, bit-exact)
#          + probes + the counter UNCHANGED across the lazy creations (gate
#          sanity). SK3 render frame 0 + the census pin (lit=338 - EQUALS the
#          compute-demo census; non-vacuity). SK4 pose F1 + oracle EXACT +
#          PIXEL MOTION (changed=417 - EQUALS the compute-demo motion; the
#          deformation is pixel-visible through the consumption path). SK5 pose
#          F2 (Ry(90-deg)) + oracle EXACT - the MATRIX-MULTIPLY witness. SK6
#          determinism (re-setup + re-pose readback diff=0; twin renders
#          framediff=0). SK7 NEUTRALITY (mesh frame A, skin ops, mesh frame B -
#          framediff=0 + non-vacuity). SK8 terminal hygiene. The PRE-SETUP U2
#          forms are ALSO pinned by the "zpre" fresh-process invocation. The P0
#          probe record (the compute-written bone-matrix SUPPORT verdict +
#          capacity math - 4096 joints at the 65536-f32 cap; the four
#          consumption-path verdicts - readback-reupload rejected (defeats the
#          purpose), texture-view rejected (no mesh integration), VertexWritable-
#          Storage not taken (native-only), Storage|VERTEX multi-usage SELECTED
#          and probe-verified; the INTRA-FRAME CHAINING verdict - single-encoder
#          two-pass EXACT, unfenced back-to-back submits STALE, fenced two-submit
#          EXACT; the error matrix - missing VERTEX/INDEX usage capturable at
#          Finish with NON-NULL handles then Path-B abort at submit, DIRECT
#          over-limit dispatch CAPTURABLE (unlike the SILENT indirect-args
#          class), one-module-two-entry-points-over-a-shared-binding-space TRAPS
#          at dispatch despite clean parse -> one module per kernel) lives in
#          render3d_common.h's part-5 section. Demo consumer:
#          experiments/compute-demo + scripts/compute-demo-check.sh (skinning
#          section: three-frame animation, bit-exact oracles, census/motion
#          pins, artifacts byte-identical across runs).
#          ROUND-131 EXTENSION (Arc C deepening part 6 - CROSS-SUBMIT COMPUTE
#          VISIBILITY SEMANTICS: the investigation round): NO new harness
#          section - this round's deliverable is the VERDICT (the hazard class
#          does not reproduce) + guard rails, landed as: (1) the full contract
#          record in render3d_common.h's part-6 section (barrier-semantics map
#          at source level - wgpu v29 computes cross-command-buffer barriers at
#          submit time via a "(wgpu internal) Transit" pass, but the Metal HAL
#          DISCARDS them in favor of driver hazard tracking + same-queue
#          ordering, which proved robust for every dependency class tested;
#          Vulkan/D3D12 implement real barriers - source-verified only, the
#          win/linux compile gap stands); (2) the part-5 chaining note refined
#          (the unfenced split shape stays CONTRACTUALLY UNSUPPORTED but is now
#          EMPIRICALLY CLEARED on macOS arm64/v29; the single-encoder shape
#          remains the verified-safe form, unchanged); (3) the demo P7
#          tight-loop witness (experiments/compute-demo: 16 consecutive
#          unfenced step submits from a fresh seed, element-wise mirror oracle
#          mismatches=0, motion=16 with the bounce branch firing at frame 4,
#          determinism diff=0) pinning the R128 cross-call-persistence verdict
#          (STRUCTURAL safety - queue ordering + PendingWrites position-0
#          write flush - not luck, not scheduling) in-repo. The REPRODUCTION
#          PROBES ARE THE TEETH (verdict-only landing; throwaway /tmp harnesses
#          deleted after the round per house discipline): their fire conditions
#          are recorded in render3d_common.h's part-6 PHASE-0 PROBE RECORD -
#          eight submit shapes x 64 frames + deep-queue 3072 consecutive
#          submits at every poll cadence + 20-rep timing analysis: ALL EXACT;
#          the POSITIVE CONTROL (reader-first ordering, srev) FIRES with the
#          exact "previous frame's value" signature (frame 1: got 10 want
#          10010), proving detection teeth - every EXACT verdict is meaningful.
#          Engine-path harness (host.m + render3d_common.c compilation unit):
#          particle lane 8x64 tight + 4x32 rb-every + 4x32 interleaved + 2x16
#          FULL-CAP (32768) all bit-exact; skinning 4x24 pose+readback EXACT;
#          compute->render across submits: census 338 + motion diff 849 +
#          determinism diff=0; mixed-lane 48 frames EXACT; error counter never
#          moved. Mitigation measurements: idle DevicePoll 0.06us; in-loop
#          fence +~1.5ms/frame (1.9x the unfenced shape - "kills asynchrony"
#          confirmed with numbers); single-encoder batching ~15-20us/pass
#          LINEAR to 64 passes; OnSubmittedWorkDone fires only under manual
#          event pumping (async notification, not a fence). NEUTRALITY: the
#          header change is comment-only and the demo witness runs inside the
#          existing compute-demo flow (its own section order preserved) - every
#          leg of THIS script stays byte-identical (verified: full green run
#          before and after the round; legs A-SK untouched).
#          ROUND-132 EXTENSION (Arc C deepening part 7 - SKINNING SHADING +
#          DEPTH INTEGRATION): section SL runs LAST (R101-R130 neutrality
#          convention). The R130 lane landed with an UNSHADED flat-color
#          fs_skin and NO depth attachment; this round integrates the mesh
#          lane's Lambert vocabulary into the skinning pipeline (fs_skin now
#          computes albedo * (ambient + (1-ambient) * max(dot(normalize(nrm),
#          light), 0)) over a 112B SkinU - vp@0, color/albedo@64,
#          light@80..95, ambient@96..111, the MatU/FogP explicit-pad pattern)
#          and wires the standing depth-stencil conventions (Depth32Float +
#          write + Less + stencil disabled state; the pass carries the module's
#          depth texture with load/clear following clear_first, clear 1.0).
#          CONTRACT FLIP (documented, R126 precedent): nh3d_compute_skin_render
#          gains light/ambient parameters; the EXISTING SK-section call sites
#          pass ambient=1.0 - the flat-color degeneration ((1-1)*lam = 0,
#          albedo*1 = albedo, byte-exact) - so EVERY pre-part-7 pin (census
#          338, motion 417, framediff 0, oracle mismatches 0) reproduces
#          EXACTLY (verified empirically: full green run before AND after).
#          SECTION SL WITNESSES: SL0 hygiene. SL1 SHADING ORACLES - a two-quad
#          strip (LEFT normal (0,0,1) bone0, RIGHT normal (1,0,0) bone1; both
#          unit + axis-aligned so every dot against light (0,0,1) is EXACTLY
#          {-1,0,1} and normalize is exact under ANY lowering - the P0 probe
#          record: WGSL normalize == the CPU n/sqrtf(x*x+y*y+z*z) mirror on
#          12/16 probes incl. chords/non-dyadic, worst case ONE ulp, zero-vector
#          NaN on both sides) at ambient 0.25 + albedo (1.0,0.6,0.2): F0 ->
#          LEFT LIT (255,153,51) + RIGHT UNLIT (64,38,13) EXACT (UNORM
#          round-to-nearest confirmed: 63.75 -> 64); F1 bone0 Rx(45-deg) ->
#          left normal (0,-0.70710677,0.70710677), self-dot EXACTLY 1.0 in f32
#          (0.70710677^2 rounds to 0.5) -> lam exact -> bytes (199,119,40)
#          robust to +-2 ulp (every channel >= 0.2 from a rounding boundary);
#          readback pins the rotated normals element-wise; the frame DIFFERS
#          across poses (pose-driven lighting response). SL2 DEPTH WITNESS -
#          re-setup at dyadic z planes (strip z=0.5 -> depth 0.5 EXACT; static
#          mesh-lane quad z=0.25 -> depth 0.25 EXACT; the P0 probe measured the
#          convention: depth-buffer value = clip_z/w DIRECTLY, visible range
#          [0,1], negative z CLIPS - z-sweep evidence); static FIRST (clear),
#          strip SECOND (load): the overlap keeps the STATIC color (self-
#          referential oracle - THE TEETH: drop the depth attachment and the
#          strip overwrites) + the depth readback pins 0.25/0.5/1.0 EXACTLY.
#          SL3 refusal battery (NULL/NaN/-inf light, NaN ambient, clear_first=2,
#          NULL host -> rc 1, counter unchanged). SL4 NEUTRALITY (mesh frame A,
#          shaded skin ops, mesh frame B - framediff=0 + non-vacuity). SL5
#          terminal hygiene. The P0 probe record (the renormalization verdicts,
#          the depth error matrix - BOTH mismatch directions CAPTURABLE at
#          Finish, the shading-scope choice evidence incl. the shadow-slot
#          binding-shape feasibility + the TextureBinding-usage requirement for
#          shader-sampled depth textures, and the perimeter-order vertex-layout
#          lesson) lives in render3d_common.h's part-7 section. Demo consumer:
#          experiments/compute-demo + scripts/compute-demo-check.sh (shaded-
#          skinning section: two-quad shading oracles, depth occlusion, pixel
#          probes, artifacts byte-identical across runs).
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
#          ROUND 107 EXTENSION (GPU-lane PBR - the FLAGSHIP cross-lane witness):
#          the TRUE engine-own oracle runs here - niubee.runtime.pbr_shade (the
#          CPU lane's actual kernel, NOT a port) computes the expected shade for
#          the SAME inputs as a GPU PBR draw (material albedo/metallic/roughness,
#          front-face normal, per-pixel view direction from the known eye, the
#          bundled light vector), and the readback byte must match its UNORM
#          clamp within +-1. Runs LAST in run() (every pre-existing leg-4 assert
#          stays byte-identical). Sequence: reset the shadow map all-lit
#          (hd_shadow_set_light default - the scene's earlier shadow render
#          would otherwise modulate the parity draws), hd_set_material +
#          hd_set_material_pbr(1), three parity points ((m,r) = (0,0.5),
#          (0.5,0.5), (1,0.3)) drawn through hd_draw_mesh_list on the near
#          cube's front face (ambient 0 - bare-kernel isolation), composite +
#          copy_pixels, element-wise compare at the center pixel with an
#          informative-probe guard (at least one point's expected byte strictly
#          between 0 and 255 - no vacuous all-saturated parity), then
#          hd_set_material_pbr(0) restore. The PBR albedo comes from the
#          material knob (NOT the atlas - deviation W3), so the oracle's base
#          color is the exact f32 material value with no u8 quantization layer.
#          ROUND 108 EXTENSION (MULTI-LIGHT SHADOW SLOTS): the slot-1 witness
#          through the hd_ wrapper chain, running LAST (every pre-existing
#          leg-4 assert stays byte-identical): hd_shadow_set_light_at(slot 1,
#          normalize(1,0,1)) + invalid-slot refusals (2 / -1 -> false), the
#          cube scene rendered into slot 1's map via hd_shadow_render_at (lazy
#          creation within the entry), hd_shadow_readback_at with the
#          L1-parameterized oracle - SURFACE-POINT DISCIPLINE (the first run
#          caught the naive version): the occ cube is VOLUMETRIC, the depth
#          buffer records the NEAREST surface along each light ray, so the
#          oracle probe sits ON the light-facing +z face (1.3,1.3,-2.7), not at
#          the cube center (the center's ray exits through the +x/+z EDGE at
#          depth ~0.5243 - the first run measured exactly that against a center
#          oracle of 0.5376 and failed, correctly); the shadow center (0.5,1.3,
#          -3.5) shares the probe's light ray (structural identity, measured
#          occ=0.53094554 vs want=0.53093594), ordering + bounds + recorded-
#          texel non-triviality (36160 texels). PER-SLOT INDEPENDENCE: changing
#          slot 0's light leaves slot 1's recorded content untouched (texel
#          count 36160->36160). Invalid-slot readback refusal (COUNT form 0).
#          SHARED-RESOLUTION REBUILD through the wrapper: set_resolution(256)
#          resets both staging lanes (slot 1 readback count 256^2), restore 512
#          (count 512^2).
#          ROUND 109 EXTENSION (GPU-LANE CASCADES): the cascade witness through
#          the hd_ wrapper chain, running LAST (every pre-existing leg-4 assert
#          stays byte-identical): local-gate refusals (enabled 2 / blend -0.1 /
#          blend 1.1 / slot 2 / render slot 2 / readback range 2 / readback slot
#          2 / zero-length -> false or COUNT 0, all BEFORE FFI), the
#          configuration volume half 8 / near 8 / far 64 + cascade ON at blend
#          0.0 - the uniform-split extreme, chosen for maximum margin: the cube
#          scene's far cube reaches vd ~33.19 at its (-2.5,-2.5,-8.5) corner, so
#          the (22,40)/blend-0.75 config's boundary CUTS THROUGH the scene (the
#          first run's range-1 readback measured 4704 non-cleared texels - the
#          far cube's back region recording there, CORRECTLY); under (8, 64)/
#          blend 0.0 the scene's vd span ~[25.2, 33.2] sits ENTIRELY in band 0
#          (band_lo 34.6, margin 1.4) - the mixed-blend formula is exercised
#          exhaustively by the C harness's section S - the cube scene rendered
#          into BOTH range targets via
#          hd_shadow_cascade_render, per-range readback counts (512^2 each) +
#          range-0 non-triviality + the WHOLE-MAP CLIP SIGNATURE (range 1's
#          z-range [34.6, 64] clips every cube surface - the map reads
#          all-cleared 1.0 exactly), the BAND-EXTENDED numeric oracle at the
#          r108 surface point (1.3,1.3,-2.7) - ON the far cube's light-facing
#          +z face, the R109 surface-point discipline carrying over,
#          front-facing under BOTH lights; its view distance 25.933 under the
#          default light maps through range 0's band-extended [8, 37.4] with
#          the split + band DERIVED in-Blood (parameterized by the config's
#          blend, no magic constants), +-0.002 tolerance; a draw through the cascade
#          variant via hd_draw_mesh_list_at (variant selection + lazy bind groups
#          fail closed within the draw - the rc witness; the C harness's S1/S3
#          pin the drawn factors exhaustively); restore hygiene (knob OFF +
#          default volume - the set clears the live maps, the extended
#          invalidation policy). The NUMERIC depth of this leg is structural +
#          one oracle point - the exhaustive per-range/seam/independence/resize
#          proofs live in the C harness's section S (this leg exercises the
#          WRAPPER chain, mirroring every prior round's division of labor).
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
#          ROUND 111 EXTENSION: leg 6 below extends this stage with the TRIO
#          witnesses (PBR parity / cascade ranges / multi-light slots) - see
#          the ROUND 111 paragraph above; leg 5a/5b/5c stay UNTOUCHED and the
#          new leg runs LAST.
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
# Teeth record (round 107, GPU-lane PBR): two independent mutations, each
# confirmed firing before reverting - (A) leg-3 Q1 parity oracle light-color
# convention inverted (the bundled raw light L[0],L[1],L[2] replaced by white
# 1.0f,1.0f,1.0f - the W6 convention bug the pre-verification probe caught
# during development): the mutant run FAILed (exit 1, "Q1 parity L0 m=0.0
# r=0.1 probe(32,32) gpu=(18,8,102) cpu=(177,51,102)" plus 35 further parity
# failures) on CORRECT data - fires alone, proving the bundled-light parity
# witness is load-bearing; (B) leg-3 Q6 refusal expectation inverted (NaN
# albedo expected ACCEPTED: == 1 -> == 0): FAIL exit 1 at leg 3 ("Q6 NaN
# albedo refused", "1 failure(s)") on CORRECT data, proving the fail-closed
# setter witness is load-bearing. Neutrality evidence: the default-mode BMP
# stays BYTE-IDENTICAL to the pre-change baseline (md5
# 9fe84cdbeebd3900f6b79a00e0355834 - re-verified after the round-107 change),
# every pre-existing leg value stays byte-identical to the documented
# baselines (leg-3 caps=15, red=784 blue=1332, depth near=230 far=247 bg=255,
# readback 0.901901901/0.968635321, witness 0.000058889/0.015015, shadow
# occ=0.558962941 cleared=238047, viz 0/255/255, phase-C (0,0,0)/(0,0,255)/
# selfR=255, K/L/M/N/O/P values unchanged incl. pres occ=0.558970273;
# leg-4 near=221 far=241, readback 0.8685352/0.944802, witness
# 0.001868546, shadow occ=0.5443425, viz 0/255/255, counters red=1296
# blue=2541; leg-5 texels=52962 pcf-inter=14 fog-shift=345) - the new Q/r107
# legs run LAST so neutrality holds by construction. Q-leg measured values
# (first green run): Q1 grid maxdiff=0 over ALL 36 probes (EXACT byte
# agreement, 34/36 informative - the strongest parity result the lane has
# produced; per-point table in the run log), Q2a/b base bytes (178,51,102)
# (Metal stores 0.7 as 178 - round-to-even at the .5 boundary vs lroundf's
# 179 - within the +-1 tolerance, empirically confirming its necessity),
# Q2c (0,0,0) exact, Q2d (0,0,51) / Q2e (0,0,102) exact (mirror-delta
# diffuse-only pins), Q3 framediff=0 x2, Q4 gpu=(72,26,35)==cpu exact,
# Q5 oracle B=1.271788 super-unit -> gpu (0,0,255) exact, Q6 framediff=0,
# Q7 resize-256 framediff=0 + restore (the PBR bind group joins the rebuild
# list cleanly), Q8 rotated-model gpu=(16,8,6)==cpu exact with cam_obj=
# (0.0981,2.0000,5.8301) = R^-1*(3,2,5) (model-aware extraction proven),
# cam-sensitivity max divergence=765 @(37,21) / informative-known best=277
# @(37,28), Q8b gpu=(39,17,221)==known-eye exact at the informative pixel,
# Q9 neutrality framediff=0 + pbr-vs-lambert framediff=1637 (additive, not
# inert). Leg-4 r107 (engine-own pbr_shade oracle): m=0,r=0.5 gpu=(28,13,10)
# cpu=(27.81,13.28,9.66); m=0.5,r=0.5 gpu=(18,9,6) cpu=(18.18,8.59,6.30) -
# EXACTLY the C-harness Q1 L1 point's bytes (cross-oracle triangulation);
# m=1,r=0.3 gpu=(1,1,1) cpu=(1.49,0.68,0.51); all diffs <= 1, informative=
# 3/3. DEFECT FOUND AND FIXED DURING THE ROUND (mechanism + repro): the draw
# -path refactor that introduced the pipeline/bind-group pair variables
# initially dropped `bg = g_3d_pcfbg` from the PCF branch - a PCF-on draw
# then assigned the 6-entry DEFAULT bind group to the 7-entry PCF pipeline
# and wgpu-native ABORTED the process ("Expected entry with binding 6 not
# found in assigned bind group layout" at wgpuCommandEncoderFinish, the
# section-N main-pipeline opt-in draw). Caught by the first full harness run
# immediately after the refactor (the abort trap fired loudly, as designed);
# fixed by restoring the PCF-branch bind-group assignment; the N-section
# witnesses are green again. No other defect surfaced.
# Teeth record (round 108, multi-light shadow slots): two independent mutations,
# each confirmed firing before reverting - (A) leg-3 R4 second-light shadow
# expectation inverted (the slot-1 occA L1-shadow pixel expected LIT/blue where
# the slot 1 map PROVABLY records the shadow - the R0 oracle proves the occluder
# depth strictly below the receiver depth there): FAIL exit 1 at leg 3 ("MUTANT-A
# R4 slot 1: occA L1-shadow pixel expected lit", "1 failure(s)") on CORRECT data
# - fires alone, proving the per-draw consumption witness is load-bearing;
# (B) leg-3 R2 invalid-slot refusal expectation inverted (slot 2 light expected
# ACCEPTED: == 1 -> == 0): FAIL exit 1 at leg 3 ("MUTANT-B R2 slot 2 light
# expected accepted", "1 failure(s)") on CORRECT data - fires alone, proving the
# fail-closed slot validation is load-bearing. Neutrality evidence: every
# pre-existing leg value stays BYTE-IDENTICAL to the documented baselines
# (leg-3 caps=15, red=784 blue=1332, depth near=230 far=247 bg=255, readback
# 0.901901901/0.968635321, witness 0.000058889/0.015015, shadow occ=0.558962941
# cleared=238047, viz 0/255/255, phase-C (0,0,0)/(0,0,255)/selfR=255, K/L/M/N/O
# values unchanged incl. pres occ=0.558970273, P band widths 0.1250/0.0600/
# 0.0250 + round-trip diff=0, Q1 grid maxdiff=0 informative=34/36, Q9 neutrality
# framediff=0 + pbr-vs-lambert framediff=1637; leg-4 near=221 far=241, readback
# 0.8685352/0.944802, witness 0.001868546, shadow occ=0.5443425, viz 0/255/255,
# newlight occ=0.5335768, counters red=1296 blue=2541, pcf framediff=105; leg-5
# texels=52962 pcf-inter=14 fog-shift=345 + default BMP untouched) - the new
# R/r108 legs run LAST so neutrality holds by construction. R-leg measured values
# (first green run): R0 occA L0=0.582900 want=0.582864, occB L0=0.571803 want=
# 0.571816, occA L1=0.550064 want=0.549718, occB L1=0.516861 want=0.516573, maps
# differ 36910/262144; R1 slot 0 diff=0 across slot 1 changes; R2 refusals
# slot0/slot1 diff=0; R3 @256 occA L0=0.582655 / occA L1=0.549574, round-trip
# diff slot0=0 slot1=0; R4 slot0 (32,38)=0,0,0 (11,32)=255,0,0 (25,32)=255,0,0 /
# slot1 (32,38)=255,0,0 (11,32)=0,0,0 (25,32)=0,0,0; leg-4 r108 occ=0.53094554
# want=0.53093594, independence texels 36160->36160. DEFECT FOUND AND FIXED
# DURING THE ROUND (mechanism + repro): the leg-4 r108 oracle first compared the
# occ cube's CENTER depth (0.5376) against the readback - but the cube is
# VOLUMETRIC and the depth buffer records the NEAREST surface along each light
# ray (the center's ray exits through the +x/+z EDGE at ~0.5243, which the first
# run measured exactly): the oracle probe must sit ON the light-facing surface
# (+z-face point (1.3,1.3,-2.7), measured 0.53094554 vs oracle 0.53093594 after
# the fix). The C-harness R0 witnesses were immune by construction (flat quad
# occluders with probes ON the surface). No other defect surfaced.
# Teeth record (round 109, GPU-lane cascades): two independent mutations, each
# confirmed firing before reverting - (A) leg-3 S1 selB0 selection zone
# expectation inverted to expect the WRONG range's factor (the O_B-shadowed hard
# band-0 probe expected 255/lit where the S0 oracle PROVES range 0 records the
# occluder at its texel - the pixel-exact oracle independently computed 0):
# FAIL exit 1 at leg 3 ("MUTANT-A S1 selection zone expectation (wrong-range
# factor would fire)", "1 failure(s)") on CORRECT data - fires alone, proving
# the range-selection witness is load-bearing; (B) leg-3 S1 seam-continuity
# bound tightened (slack 4.0 -> 0.5 bytes): FAIL exit 1 at leg 3 ("S1 SEAM JUMP
# at vd=29.6569: 10 -> 19 (max 8.6)" + "S1 seam scan: pixel-exact crossfade
# oracle + continuity within the band", "1 failure(s)") on CORRECT data - the
# legitimate crossfade steps exceed a zero-ish tolerance, proving the continuity
# witness is load-bearing. Neutrality evidence: every pre-existing leg value
# stays BYTE-IDENTICAL to the documented baselines (leg-3 caps=15, red=784
# blue=1332, depth near=230 far=247 bg=255, readback 0.901901901/0.968635321,
# witness 0.000058889/0.015015, shadow occ=0.558962941 cleared=238047, viz
# 0/255/255, phase-C (0,0,0)/(0,0,255)/selfR=255, K/L/M/N/O/P/Q/R values
# unchanged incl. pres occ=0.558970273, R0-R4 as recorded above; leg-4 near=221
# far=241, readback 0.8685352/0.944802, r107 parity + r108 values unchanged;
# leg-5 texels=52962 pcf-inter=14 fog-shift=345 + default BMP untouched) - the
# new S/r109 legs run LAST so neutrality holds by construction. S-leg measured
# values (first green run): S0 split mid=29.998596 band=[29.598667, 30.398525],
# occA=0.524220 want=0.524117, occB=0.449452 want=0.449464, recvQ=0.911905
# want=0.911690, recvR=0.082609 want=0.082641, maps differ 24097/262144; S1
# framediff=324, selB0 B=0 oracle=0, selB1 B=255 oracle=255, seam scan 38
# pixels / 23 intermediate / 22 continuity / 0 bad; S2 slot 0 diff=0; S3 @256
# occA=0.524245 want=0.524117, round-trip diff=0; S4 neutrality framediff=0;
# S5 refusals diff=0/0; leg-4 r109 oracle pt vd=25.9328 got/want within 0.002,
# range-0 texels non-trivial, range-1 all-cleared. DEFECTS FOUND AND FIXED
# DURING THE ROUND (mechanism + repro, all harness/probe-side - NO product
# defect surfaced): (1) the S scene builder passed add_quad_at's base_v/base_i
# as 6/12 ALONGSIDE pointer offsets - but base_v/base_i offset WITHIN the passed
# pointers (the J/Q/R convention passes 0/0), so mesh 1's indices landed at
# sidx[12..17] (mesh 1 drew from ZEROED indices - an EMPTY draw WITHOUT aborting,
# the R108 trap family recurring) and mesh 2's call wrote sidx[24..29] PAST the
# 18-entry array (BSS overflow); caught by the S0 readback oracle (occA reading
# the receiver-behind value 0.903 instead of the occluder's 0.524); fixed to the
# house convention (pointer offsets only). (2) the pixel-exact oracle's vertex
# lsp used the RAW rational light form (|L| = 1.0607) in its closed-form vd -
# a systematic +0.35 vd offset inflating every oracle expectation; the
# standalone probe's matrix-based version was immune (viewproj_band normalizes
# internally); fixed by normalizing first. (3) PRE-WIRING (probe-side, the
# abort-trap discipline earning its keep): entry-point string-length errors
# TWICE ('fs_mesh_cascade' 15 not 14 chars, 'fs_mesh_cdebug' 14 not 13 -
# truncated names abort pipeline creation); a COPY_BYTES_PER_ROW_ALIGNMENT
# violation on an 8x8 atlas upload (32-byte rows abort; padded to 256); a
# queueWriteBuffer target missing COPY_DST (usage-flag abort); and the SILENT
# corruption class - vp[15] = 1.0 instead of 0.0 in the probe's inline
# perspective upload (w_clip = d+1 compressed EVERY rasterized footprint by
# d/(d+1): systematic oracle offsets growing with distance from screen center +
# an occluder footprint bleeding into probe pixels - caught ONLY by the
# readback oracles, no abort no visible error). Probe-side lessons recorded:
# the pixel-exact oracle must reproduce the fragment's SCREEN-AFFINE interpolant
# chain (on the planar receiver this equals the pixel-center world-point value -
# barycentric identity, verified), and footprint-membership tests must use the
# FULL parallelogram (a center-distance heuristic misjudged a point inside O_A's
# right edge - light_x 3.395 within [1.513, 3.454] - whose texel correctly held
# the occluder's depth). Leg-4-side: the first r109 run's range-1 clip signature
# failed (4704 non-cleared texels) because the (22,40)/blend-0.75 config's
# boundary CUTS THROUGH the cube scene (the far cube's back region records in
# range 1, correctly) - the leg's config moved to (8, 64)/blend 0.0 (scene
# entirely in band 0, margin 1.4); the mixed-blend formula stays exhaustively
# covered by the C harness's S section.
# Teeth record (round 111, demo3d FX trio sustained-loop witnesses): one
# independent mutation, confirmed firing before reverting - (A) leg-6 cascade
# range-1 expectation inverted (CR1 -le 0 -> CR1 -ne 0, i.e. EXPECT zero
# recorded texels where the uniform-split map PROVABLY records 37455 - the
# r0==r1 point-symmetry identity documented above): FAIL exit 1 at leg 6
# ("MUTANT-A leg 6 cascade range-1 texels expected zero but measured 37455")
# on CORRECT data - fires ALONE (legs 1-5 green first), proving the per-range
# cascade non-triviality assert is load-bearing. Neutrality evidence: the
# default-mode BMP stays BYTE-IDENTICAL to the pre-change baseline (md5
# 9fe84cdbeebd3900f6b79a00e0355834 - captured BEFORE the demo3d change and
# re-verified after every run), default mode prints ZERO demo3d-fx lines
# (leg 5a, UNTOUCHED), the FX BMP differs from the default (leg 5c - additive,
# not inert), and every pre-existing leg value stays byte-identical to the
# documented baselines (leg-3 red=784 blue=1332 ... pres occ=0.558970273
# texels 30855/30855; leg-4 near=221 far=241, readback 0.8685352/0.944802,
# witness 0.001868546, shadow occ=0.5443425, viz 0/255/255, counters
# red=1296 blue=2541, pcf framediff=105, r107/r108/r109 values unchanged;
# leg-5 texels=52962 pcf-inter=14 fog-shift=345) - the new leg 6 runs LAST so
# neutrality holds by construction. Leg-6 measured values (first green run):
# pbr parity gpu=(27,53,23) want=(27,52,22) dmax=441 inf=3 (the engine-own
# pbr_shade oracle INSIDE the sustained loop; dmax 0.441 bytes within the +-1
# UNORM tolerance - Metal round-to-even vs the f32 expectation, the Q2a/b
# precedent; all three channels strictly intermediate - no vacuous saturation);
# cascade ranges r0=37455 r1=37455 diff=52962 (blend=0.0; r0 == r1 EXACTLY by
# the scene's point symmetry about the origin under the uniform split - the two
# half-spaces record equal areas; diff == the full footprint 52962 - overlap
# strips encode differently under the two band-extended mappings, exclusive
# strips clear-vs-record); ml texels s0=52962 s1=5760 (s0 == W1's count
# EXACTLY - the appended passes do NOT disturb the R106 lane, the stability
# witness; s1 cube-only because slot 1's horizontal light leaves the ground
# plane EDGE-ON - zero projected area - a caller-discipline entry: horizontal
# lights give horizontal receivers no shadow coverage). SUSTAINED-LOOP VERDICT:
# first green run - NO sequencing/interaction defect surfaced (the R103
# cross-lane buffer-reuse, R105 stale-handle, and R108 dropped-assignment trap
# families did NOT reproduce under per-frame repetition of shadow-render -> PCF
# draws -> fog -> PBR draws -> cascade render -> cascade draws -> slot-1 render
# -> two-slot indexed draws across 14 frames with deliberate per-frame PBR/
# cascade knob toggles and interleaved readbacks). The trio (PBR/multi-light/
# cascade) is now sustained-loop-verified alongside R106's shadow+PCF+fog
# chain. ABORT-TRAP PRE-VERIFICATION JUDGMENT (documented deviation from the
# standalone-probe norm): no standalone probe - the per-frame sequence is a
# STRAIGHTFORWARD COMPOSITION of already-leg-verified calls (Q/S/R sections +
# leg-4 r107/r108/r109; every lazy bind-group creation individually proven),
# ALL matrices come from the engine's builders (the probe-side silent-
# corruption class was hand-built-matrix bugs), and the oracle-parity witness
# covers the silent-corruption class while the fail-closed rc gates make the
# abort family fire loudly; the fx-stage run IS the real-Metal sustained
# execution - first run green on the FIRST attempt.
#
#          ROUND 134 EXTENSION (GPU-lane material honoring - the import arc's
#          crossover): the DEFAULT mesh-lane fragment stage now consumes the
#          MatU material uniform at binding 6 (albedo factor x atlas texel +
#          additive emission + unlit bypassing lighting AND shadow), the
#          R107/R112 module-state setter family gains the unlit sibling
#          (nh3d_set_material_unlit_3d), and the MatU upload is UNCONDITIONAL
#          (the BiasU per-draw pattern; the PBR branch keeps its camera
#          extraction fail-closed). SECTION MA witnesses the default-lane
#          contract on the standing tile atlas (NO second upload - the bind
#          group captured the atlas view at creation): MA1 default-state
#          degeneration (raw texels EXACT - the neutrality mechanism measured
#          at the harness level), MA2 albedo x texture (factor (0.4,0.8,0.2):
#          red (102,0,0) / blue (0,0,51) integer-exact; gray (51,102,26) with
#          margins 0.2/0.4/0.4 from the .5 boundaries), MA3 emission addition
#          (gray (179,191,179) unclamped EXACT - the per-channel proof; red/
#          blue clamp documented) + zero-inertness (byte-identical to MA1),
#          MA4 unlit bypass (flat oracle under BOTH lights + LIGHT-DIRECTION
#          INVARIANCE framediff=0 + flag-off control k=0.5 EXACT + consumed),
#          MA5 refusal battery (enabled outside {0,1} / NULL host -> rc 1 +
#          behavioral no-mutation framediff=0), MA6 determinism (twin renders
#          framediff=0), MA7 terminal hygiene (error counter at baseline).
#          Q9/T4 PIN-FLIP (honest accounting, the R126 precedent): those two
#          standing neutrality witnesses compared knob-off redraws against the
#          Q0 baseline while the Q/T sections' dirty material state was in
#          place - invisible pre-round-134 (only the PBR variant consumed it),
#          visible now (the default lane consumes it too - the arc's feature;
#          the dirty-state redraw measures framediff 1728). They now restore
#          the DEFAULT material state before the comparison; their INTENT
#          (knob-off path == baseline) is preserved under the refined
#          contract, and EVERY other standing line stays byte-identical
#          (measured diff against the pre-change capture: the 183 baseline
#          [hdcheck] lines reproduce EXACTLY; only the four new MA framediff
#          diagnostics append).
#          P0 PROBE RECORD (standalone real-Metal probe, macOS arm64 /
#          wgpu-native v29, BEFORE wiring - the house abort-trap discipline):
#          (1) the NEW fs_mesh source (MatU binding 6) parses/validates/draws;
#          (2) NEUTRALITY MEASURED: old-vs-new fs_mesh on the same scene at
#          the default material state = framediff 0 BYTE-IDENTICAL (no codegen
#          drift from the module recompile); (3) per-knob exact-byte oracles:
#          albedo x texture (100,40,10), emission addition (251,142,193),
#          unlit light-invariance framediff 0 + flat oracle (80,32,8) +
#          flag-consumed vs the k=0.5 lit control (40,16,4) EXACT; (4) the
#          SUBSET-layout question resolved: a pipeline whose layout is the NEW
#          7-entry main layout runs a shader declaring ONLY bindings 0-5 (the
#          USER/MRT lanes wrap g_3d_main_blay and inherit the entry
#          automatically - unused-by-shader layout entries are legal);
#          (5) Q5: the shipping kMesh3dPbrWgsl (pad4->unlit rename + the
#          base+emission early return) parses and the PBR unlit path draws
#          (102,153,204) EXACT + flag-consumed vs the kernel path; (6) the
#          probe CAUGHT a live validation class (a Depth32Float target used as
#          a COLOR attachment in the probe's own shadow-clear pass - fixed to
#          the engine's depth-stencil-only clear shape) and exercised the
#          counter-gate guard (CB-fired window -> never submit; the R117
#          contract). TEETH (mutate-fire-revert, recorded): M1 dropped the
#          albedo factor from fs_mesh -> MA2 + MA4 flat/control oracles FIRED
#          (3 failures); M2 gutted the unlit early return -> MA4
#          light-invariance FIRED (the precise teeth for that mutation: under
#          malA the lit path degenerates to the unlit result, so only the
#          cross-light comparison catches it); both reverted, green restored.
#          WIN/LINUX STATUS (honest standing gap): the three per-host wrappers
#          (host.m / host_linux.c / host_win.c - nh3d_set_material_unlit_3d)
#          are PATTERN-VERIFIED against each file's own nh3d_set_material_pbr_3d
#          sibling incl. the round-102 field audit (mac/linux ow/oh CAST to
#          u32; win client_w/client_h ALREADY u32 - NO cast) and the R104
#          package.blood ffi.symbols allowlist carries the new symbol; they are
#          NOT compiled on this macOS arm64 machine (the standing cross-platform
#          gap - the lead's integration loop owns the win/linux legs).
#          ROUND 135 EXTENSION (GPU-lane alpha blending + PBR MR completion):
#          section MB runs LAST (R101-R134 neutrality convention). MB1
#          OPAQUE-PATH NEUTRALITY: alpha explicitly 1.0 keeps the binary
#          pipeline - the raw-texel degeneration oracle holds. MB2 TRANSLUCENT
#          SRC-OVER ORACLE: a flat emission canvas (100,100,100) then a
#          translucent overlay (emission (200,50,150), alpha 0.5 -> ea = 0.5 x
#          texel_alpha(1.0) exact) composites to (150,75,125) EXACT at every
#          probe - the hardware SrcAlpha/OneMinusSrcAlpha/Add blend matches
#          the hand-computed integer src-over. MB3 DEPTH CONVENTION (the sw3d
#          transparent-does-not-write-depth parity): (a) a lone translucent
#          draw leaves the cleared depth EXACTLY 1.0 (f32 readback); (b) a FAR
#          translucent overlay behind a near opaque depth writer is OCCLUDED
#          (the Less test is RETAINED); (c) two stacked translucent layers
#          BOTH blend (neither writes depth) to (125,114,163) EXACT. MB4
#          METALLIC/ROUGHNESS STRUCTURAL PIN (the R133 precedent, GPU side):
#          the binary stage IGNORES m/r (an m=0/r=1 vs m=1/r=0 render is
#          BYTE-IDENTICAL, framediff 0; the Q-section grid pins the PBR
#          variant's kernel arithmetic against the CPU oracle). MB5 ALPHA
#          SETTER REFUSALS + DOMAIN + NO-MUTATION: NULL/NaN/+-inf refuse
#          closed (rc 1) with a SHARP single-alpha no-mutation proof (the
#          reference frame at (101,51,78) rebuilds byte-identically after the
#          refusals with NO setter call between); finite out-of-domain values
#          ACCEPT and clamp fail-safe (alpha=-0.5 -> coverage 0 -> the frame
#          stays the canvas EXACTLY; alpha=1.5 -> the selection rule keeps the
#          OPAQUE path -> raw overwrite EXACTLY). MB6 DETERMINISM: the full
#          canvas+fg sequence twice byte-identical AND equal to the MB2
#          reference (cross-section consistency). MB7 terminal hygiene (error
#          counter at baseline + defaults restored). The new MatU alpha field
#          rides the EXISTING 64B buffer (the former pad0 slot @12 renamed -
#          NO size change; the R134 pad4->unlit precedent).
#          P0 PROBE RECORD (standalone real-Metal probe, macOS arm64 /
#          wgpu-native v29, BEFORE wiring - the house abort-trap discipline):
#          (1) the blend-state pipeline (SrcAlpha/OneMinusSrcAlpha/Add +
#          depthWriteEnabled FALSE) validates on the mesh-lane shape (7-entry
#          layout + BGRA8Unorm + Depth32Float stencil-off dss); (2) CLOSED-FORM
#          src-over oracles exact on BOTH fragment paths (unlit + lit k=1.0);
#          (3) the alpha@12 offset verified end-to-end (a distinctive per-field
#          upload pattern excludes every wrong-offset alternative); (4) the
#          depth-convention triple (no-write f32-exact / test-retained /
#          stacking); (5) submission order IS painter's order (a swapped
#          composite differs - framediff > 0; no z-sort in MVP); (6) NEUTRALITY
#          MEASURED: old-vs-new default module (pad0->alpha rename) framediff
#          0 even with a DIRTY alpha field uploaded (the field is inert for
#          fs_mesh/fs_mesh_pbr); (7) ea=1.0 through the transparent pipeline
#          is RGB overwrite-equivalent (the sw3d a>=1 parity); (8) NO per-draw
#          blend-enablement API exists in v29 (header audit) - the pipeline-
#          variant shape is the only option. The probe ALSO caught two live
#          validation classes of its OWN (COPY_BYTES_PER_ROW_ALIGNMENT on an
#          undersized atlas copy; a mapped buffer used as a copy destination -
#          both production patterns already guard these). TEETH (mutate-fire-
#          revert, recorded): see the final report (drop the blend state ->
#          MB2 fires; corrupt the alpha upload -> MB2/MB3 fire; depth-write ON
#          -> MB3c fires). WIN/LINUX STATUS: the three per-host wrappers
#          (nh3d_set_material_alpha_3d) are PATTERN-VERIFIED against each
#          file's own nh3d_set_material_unlit_3d sibling incl. the round-102
#          field audit (mac/linux ow/oh CAST to u32; win client_w/client_h
#          ALREADY u32 - NO cast) and the R104 package.blood ffi.symbols
#          allowlist carries the new symbol; they are NOT compiled on this
#          macOS arm64 machine (the standing cross-platform gap).
#          ROUND-136 EXTENSION (Arc C deepening part 10 - SKINNING-LANE
#          MATERIALS, the post-R135 gap-list item #3): fs_skin now mirrors the
#          mesh lane's R134 material vocabulary - albedo-factor x atlas texel
#          (GATED by the new nh3d_set_skin_texture knob, DEFAULT OFF), additive
#          emission + unlit bypass riding the engine's SHARED MatU uniform
#          (binding 4 of the skinning lane's NEW seven-entry bind-group layout -
#          the shared g_3d_matub / h->atlas_view / h->sampler handles at
#          bindings 4/5/6, the shadow-resource sharing precedent applied to
#          materials), so the R107/R112/R134/R135 setter family spans BOTH
#          lanes with zero new state sources. The transparent skinning variant
#          (kSkinRenderAlphaWgsl; color.a < 1.0 selection - src-over blend +
#          depth-write OFF, test retained) wraps the SHARED layout (zero new
#          capture sites). SECTION SC witnesses the landing: SC1 default-state
#          degeneracy (the SL1-F0 flat-albedo bytes reproduce EXACTLY - the
#          neutrality mechanism measured at the harness level), SC2 albedo x
#          texture (red (102,0,0) integer-exact; gray (51,102,26) margins
#          0.2/0.4/0.4), SC3 emission addition (gray (179,191,179) unclamped
#          EXACT) + zero-inertness framediff=0, SC4 unlit bypass (flat oracle +
#          LIGHT-DIRECTION INVARIANCE framediff=0 + flag-off control + consumed),
#          SC5 alpha variant (src-over (150,75,125) EXACT over the (100,100,100)
#          canvas + the ENGINE-proven depth readback pins the no-write 0.25
#          EXACT + test-retained occlusion + a=1.0 opaque-path parity), SC6
#          refusal battery + no-mutation, SC7 determinism, SC8 terminal hygiene.
#          P0 PROBE (standalone real-Metal/v29 artifact, pre-wiring per the
#          abort-trap discipline): the shared-handle binding shape validates
#          with ZERO captured errors (incl. a SECOND group over the same
#          handles); the material vocabulary composes at exact dyadic oracles;
#          the default-state old-vs-new degeneracy is framediff=0; the alpha
#          variant's src-over/no-write/test-retained/stacking all witness
#          exact; the error matrix re-proved the counter-gate load-bearing
#          (float-view-into-depth-entry / missing-TextureBinding-usage /
#          comparison-sampler-into-filtering-entry ALL capturable with NON-NULL
#          handles; an undersized uniform binding is SILENT at CreateBindGroup -
#          unreachable via the production path, documented). Probe-side
#          artifacts recorded honestly: the standalone depth-texture copy
#          truncated at 16 rows (the ENGINE's nh3d_depth_readback is
#          production-proven - SL2 pins it byte-exact at row 45 - and SC5c uses
#          it); COPY_BYTES_PER_ROW_ALIGNMENT fired on the probe's own first
#          atlas copy (the house trap re-confirmed). TEETH (mutate-fire-revert,
#          recorded): see the final report. WIN/LINUX STATUS: the new wrapper
#          (nh3d_set_skin_texture_3d) is PATTERN-VERIFIED against each file's
#          own nh3d_set_material_alpha_3d sibling incl. the round-102 field
#          audit (mac/linux ow/oh CAST to u32; win client_w/client_h ALREADY
#          u32 - NO cast) and the R104 package.blood ffi.symbols allowlist
#          carries the new symbol; they are NOT compiled on this macOS arm64
#          machine (the standing cross-platform gap).
#          ARC C PART 12 EXTENSION (GPU TANGENT CONSUMPTION): section TG runs
#          LAST (R101-R137 neutrality convention). The import arc's top
#          follow-up closed: mesh_flatten_tan's stride-48 stream (pos3 nrm3
#          uv2 tan4 - the first 8 floats per vertex BYTE-IDENTICAL to
#          mesh_flatten's stride-32 output) crosses nh_draw_mesh_tan_3d, whose
#          split-when-inert routing renders tangent-bearing meshes IDENTICALLY
#          to their twins whenever no NRM is consumed (TG1 framediff=0 - the
#          plumbing-inertness pin), and the LIFTED kind-1 binding feeds the
#          lazily created tan-NRM pipeline variant (stride-48 vertex state +
#          the vec4f tangent interpolant + binding 10 + fs_mesh_pbr_tbn - the
#          PBR kernel with the R137-mirrored TBN prefix: Gram-Schmidt with the
#          tt <= 1e-12 degenerate guard, B' = cross(N_hat, T') x sign(W), t =
#          ((2r-1)*sc, (2g-1)*sc, 2b-1), n' = normalize(T't.x + B't.y + N t.z)).
#          TG1 INERTNESS (framediff=0 vs the stride-32 twin under the PBR
#          chain); TG2 refusal battery (NULL pointers / zero counts / capacity
#          overflow -> rc 1 + behavioral no-mutation); TG3 FLAT-BLUE NEAR-
#          IDENTITY + DUAL ORACLE (the R137 CPU-arm anchor: the tbn frame AND
#          the geometric frame each match the tg_tbn+pbr_oracle expectation
#          within +-1; the two frames stay inside the measured near-identity
#          band - at roughness 1 the GGX D term is normal-INDEPENDENT); TG4
#          RED-DOMINANT TILT (oracle +-1 + consumed beyond the band - at
#          ambient 0 the B channel reads ~181 vs the geometric 255; the demo
#          leg's measured saturation lesson inverted into a discriminator);
#          TG5 HANDEDNESS MIRROR (green-dominant under the OFF-AXIS malB light
#          - with malA the kernel would be blind to the bitangent's y-sign:
#          w=+1 lights, the w=-1 twin lands in shadow via the facing guard;
#          each frame oracle-exact, the pair discriminates); TG6 NRM-ABSENT
#          byte-identity (cleared kind routes the split path -> the geometric
#          stage's pipeline + uniforms exactly); TG7 GATE FALLBACK (a partial-
#          tangent stream fails the C-side per-draw scan -> geometric-normal
#          verbatim == the reference frame); TG8 NRM SCALE (NaN/inf/NULL-host
#          refusals + 2.0 changes the frame - pad2 consumed); TG9 DETERMINISM
#          (twin renders + no state drift vs TG3); TG10 the error counter STILL
#          at the section baseline. ST6's kind-1 refusal pins FLIP with
#          justification (the R137 two-pin-flip precedent): the set/clear pair
#          now ACCEPTS (rc 0) and the no-mutation proof extends over the
#          bind+clear cycle. PRE-VERIFICATION RECORD (the standalone real-Metal
#          probe, /tmp throwaway - deleted after landing): the stride-48 layout
#          + Float32x4 tangent attribute + vec4f interpolant validate; the WGSL
#          TBN math (normalize/cross/dot/select confirmed in naga v29) matches
#          the closed-form C oracle BYTE-EXACT (flat-blue / red-tilt / mirror /
#          degenerate-fallback all d=(0,0,0)); the side-stream alternative
#          (two vertex buffers) validates but is NOT chosen (one FFI array +
#          one SetVertexBuffer call wins); the 11-entry layout (binding 10 =
#          NRM) validates + samples cleanly; device limits documented (stride
#          2048 / 16 attributes / 16 inter-stage variables - far inside); the
#          pipeline/pass depth-format mismatch panic class re-confirmed (the
#          counter-gate does NOT catch it - the lane's pass carries the
#          matching attachment). WIN/LINUX STATUS: the two new wrappers
#          (nh_draw_mesh_tan_3d / nh3d_set_material_nrm_scale_3d) are
#          PATTERN-VERIFIED against each file's own nh_draw_mesh_3d /
#          nh3d_set_material_occ_strength_3d siblings incl. the round-102
#          field audit (mac/linux ow/oh CAST to u32; win client_w/client_h
#          ALREADY u32 - NO cast) and the R104 package.blood ffi.symbols
#          allowlist carries both new symbols; they are NOT compiled on this
#          macOS arm64 machine (the standing cross-platform gap).
#          ARC C PART 14 EXTENSION (GPU multi-UV - the import arc's top
#          remaining item post-R139): mesh_flatten_uv1's stride-60 stream
#          (pos3 nrm3 uv2 tan4 uv1_2 + the uv1-presence flag = 15 floats per
#          vertex; the first 12 floats byte-identical to mesh_flatten_tan's
#          output) crosses nh_draw_mesh_uv1_3d, whose split-when-inert routing
#          renders uv1-bearing meshes IDENTICALLY to their twins whenever no
#          routing is requested, and whose ACTIVE path draws through the
#          multi-UV variant (fs_mesh_pbr_uv1: the fs_mesh_pbr kernel with the
#          MR/OCC/EMI sampling coordinates routed through select(uv0, uv1) on
#          the UvcU binding-15 flags). SECTION SU witnesses: SU0 carrier state
#          (PBR ON + UNLIT ON + albedo BLACK + emission WHITE -> out = emv =
#          emi_texel EXACTLY) + the setter battery (ARC C PART 15 PIN FLIP:
#          kind 1 NRM ACCEPTS - the composed tan+uv1 variant lifted the
#          deferral, the R138 two-pin-flip precedent; unknown kinds / bad `on`
#          / NULL host still refuse); SU1 PLUMBING-INERTNESS (framediff=0 vs
#          the stride-32 twin AND vs the uv1-less twin; the center pixel
#          anchors the carrier: emi_texel(uv0) = RED EXACTLY under the standard
#          stage); SU2 DISCRIMINATION (EMI route ON -> the RIGHT half BLUE
#          EXACTLY; the frame differs from the inert frame; flag-OFF restores
#          the inert frame BYTE-IDENTICALLY - bidirectional consumption); SU3
#          REFUSAL BATTERY (partial-uv1 + route -> rc 1; PBR-off + route -> rc
#          1; the post-refusal redraw equals the pre-refusal frame byte-
#          identically - the silent-wrong class "routed slot onto uv0" is
#          refused, not rendered); SU4 MR FLAG CONSUMPTION (per-kind
#          independence, framediff > 0 under LIT PBR with a two-region MR
#          texture); SU5 DETERMINISM + the error counter STILL at the section
#          baseline.
#          ARC C PART 15 EXTENSION (COMPOSED tan+uv1 shader variants - the
#          shader arc's top remaining item post-R140): section TV runs LAST.
#          The composition lands ONE pipeline variant (fs_mesh_pbr_tbn_uv1)
#          carrying the R138 TBN prefix AND the R140 select() routing - a
#          stride-60 stream with BOTH tangents and uv1 consumes normal mapping
#          AND uv1 slot discrimination in a single draw - and LIFTS the kind-1
#          route refusal (nh3d_set_slot_uv1 accepts kind 1; the SU0b pin flips
#          with justification above). TV witnesses: TV0/TV0b carrier state +
#          the kind-1 set/clear lift + the remaining refusals; TV1 COMPOSITION
#          CONSUMPTION (the MR route triggers the composed path; kind-1 OFF ->
#          NRM via uv0 = flat-blue near-identity matching the TG3-translated
#          tg_tbn+pbr_oracle oracle +-1; kind-1 ON -> via uv1 = red tilt
#          matching the TG4-translated oracle +-1; the pair DIFFERS beyond the
#          near-identity band - a dead TBN block OR a dead select() routing
#          each collapses it); TV1b BIDIRECTIONAL (flag-off restores frame A
#          BYTE-IDENTICALLY); TV2 REFUSAL BATTERY (partial-tangent + kind-1 ->
#          rc 1; NRM-unbound + kind-1 -> rc 1 - the white default decodes to a
#          NON-identity perturbation; PBR-off + kind-1 -> rc 1; the clears/
#          rebinds exercise the extended rebuild paths - the composed variant's
#          bind group joins the slot-rebuild seventh capture site; the post-
#          refusal redraw equals the pre-refusal frame byte-identically); TV3
#          DETERMINISM + the error counter STILL at the section baseline. The
#          SHADOW PREMISE is the TG/MA0/MB0/ST all-lit precedent (no section
#          between TG and TV renders a shadow map). PRE-VERIFICATION RECORD
#          (the standalone real-Metal probe, /tmp throwaway - deleted after
#          landing): the composed stride-60 six-attribute layout + the MERGED
#          kernel (TBN prefix + select() routing composing VERBATIM - no kernel
#          rewrite; the only structural change is the UvcU pad slot renamed
#          nrm_uv1) + the 16-entry bind-group layout validate on real Metal /
#          v29; the pixel-level joint proof: frame A (nrm_uv1=0: NRM via uv0 =
#          flat blue, center B=255) vs frame B (nrm_uv1=1: via uv1 = red tilt,
#          center B=181 - EXACTLY TG4's measured value, the cross-lane
#          translation confirmed) differing under the flag ALONE (framediff
#          576); device limits measured: maxInterStageShaderVariables 31 /
#          maxVertexAttributes 31 / maxVertexBufferArrayStride 2048 /
#          maxBindGroups 8 (the R140 record's 16-inter-stage figure was a
#          different query path; both readings leave huge headroom); ERROR
#          CLASSES recorded: staging buffers used as BOTH queue-write target
#          and copy source need the usage-flag UNION CopyDst|CopySrc (each half
#          alone panics at submit); a depth texture's DEPTH_STENCIL_WRITE usage
#          is EXCLUSIVE within a pass scope (the sampled shadow map can NEVER
#          double as the pass depth attachment); readback mapping requires the
#          MapRead usage flag + the map-after-submit + DevicePoll(wait=true)
#          ordering; a second wgpuQueueWriteBuffer overwrites shared staging
#          BEFORE the first encoder's copies run (each pixel-set needs its own
#          write+copies+submit pair); frame-to-frame depth Load + identical
#          geometry fails the strict Less test (per-frame depth clear).
#          WIN/LINUX STATUS: NO new wrappers/symbols (the composition rides the
#          existing nh_draw_mesh_uv1_3d / nh3d_set_slot_uv1_3d entries); the
#          two existing wrappers are PATTERN-VERIFIED against each file's own
#          siblings incl. the round-102 field audit (mac/linux ow/oh CAST to
#          u32; win client_w/client_h ALREADY u32 - NO cast) and package.blood's
#          ffi.symbols allowlist is UNCHANGED (R104 applies only to new _3d
#          symbols); they are NOT compiled on this macOS arm64 machine (the
#          standing cross-platform gap). PRE-VERIFICATION
#          RECORD (the standalone real-Metal probe, /tmp throwaway - deleted
#          after landing): the stride-60 layout + six attributes + the vec2f
#          uv1 @location(4) interpolant + the f32 flag @location(5)
#          interpolant validate; the vec2f select() coordinate routing samples
#          DIFFERENTLY under flag 0 vs 1 with exact red/blue half-split
#          oracles; the garbage-tan DECLARED-BUT-IGNORED case moves no pixel;
#          the 16-entry layout (tan-NRM's 15 + binding 15 UvcU) validates +
#          binds + samples cleanly; device limits documented (stride 2048 / 16
#          attributes / 16 inter-stage variables / 4 bind groups - far inside);
#          ERROR CLASSES recorded: a vertex-attribute FORMAT mismatch is
#          SILENTLY ACCEPTED at creation AND draw time on v29 (structural
#          mirroring + witnesses are the only defense); an uncovered shader
#          input location is REFUSED via the counter BUT RETURNS A NON-NULL
#          HANDLE - using it panics at SUBMIT time (the R117 counter-gate
#          discipline is load-bearing); offset >= stride and attribute count >
#          16 refuse via the counter; the errrow class RE-CONFIRMED (unaligned
#          bytesPerRow = FATAL Path-B abort). WIN/LINUX STATUS: the two new
#          wrappers (nh_draw_mesh_uv1_3d / nh3d_set_slot_uv1_3d) are
#          PATTERN-VERIFIED against each file's own nh_draw_mesh_tan_3d /
#          nh3d_set_material_nrm_scale_3d siblings incl. the round-102 field
#          audit (mac/linux ow/oh CAST to u32; win client_w/client_h ALREADY
#          u32 - NO cast) and the R104 package.blood ffi.symbols allowlist
#          carries both new symbols; they are NOT compiled on this macOS arm64
#          machine (the standing cross-platform gap).
#          ARC C PART 16 (baseColor texCoord routing): SECTION BU mirrors the
#          R140 CPU arm's Sw3DMat.base_tex_uv1 semantics GPU-side - the base-
#          color atlas sample routes to uv1 inside the two stride-60 variants
#          (the ONLY stages carrying both a uv1 interpolant and the binding-15
#          UvcU; the signal rides the uniform's FIFTH field @16, INDEPENDENT
#          of the four slot flags - glTF's baseColorTexture.texCoord is its
#          OWN field). The P0 probe extracted the production module strings
#          VERBATIM and measured OLD-vs-NEW on real Metal/v29: the 20-byte
#          UvcU + bind-group entry validate cleanly; the gated var-btex shape
#          (white-literal default; textureSample inside a UNIFORM branch)
#          parses/codegens; NEUTRALITY framediff=0 at flag 0 on BOTH kernels;
#          DISCRIMINATION exact (flag 1 samples the uv1 lane: right-half BLUE /
#          left-half RED); albedo x texel composition exact (0.5 x blue -> B =
#          128 UNORM RN); determinism framediff=0; ERROR CLASSES recorded: a
#          queue-write target needs COPY_DST usage alongside COPY_SRC; bpr=4 on
#          a 1x1 copy is the FATAL Path-B abort (RE-CONFIRMED - structural
#          256-alignment holds even for single-texel uploads); a non-comparison
#          sampler in a Comparison entry fires the counter (the R117 errbind
#          class re-confirmed). BU witnesses: BU0/BU0b carrier state (UNLIT
#          under PBR ON, albedo WHITE + emission ZERO -> out = btex EXACTLY) +
#          the setter battery (on=2/-1/NULL refuse); BU1 DEFAULT frame (base
#          OFF -> WHITE - the pre-part-16 W3 behavior); BU2 DISCRIMINATION (base
#          ON + gate pass -> BLUE texel via uv1 EXACTLY; differs from BU1); BU3
#          MESH-GATE INERT (uv1-less twin + base ON -> WHITE BYTE-IDENTICAL to
#          BU1 - the R140 CPU arm's factors-only outcome, NEVER a uv0 landing);
#          BU4 UV0-vs-UV1 CROSS-LANE pair (the binary lane samples the SAME
#          atlas through uv0 -> RED EXACTLY; RED != BLUE proves the base texture
#          samples differently per UV set); BU5 RESTORE + DETERMINISM (flag-off
#          restores BU1 byte-identically; twin renders identical + equal to BU2);
#          BU6 REFUSAL (base ON + PBR OFF -> rc 1; post-refusal redraw equals
#          the pre-refusal frame byte-identically); BU7 error counter unchanged
#          + terminal hygiene. WIN/LINUX STATUS: ONE new wrapper per host
#          (nh3d_set_material_base_tex_uv1_3d) PATTERN-VERIFIED against each
#          file's own siblings incl. the round-102 field audit (mac/linux ow/oh
#          CAST to u32; win client_w/client_h ALREADY u32 - NO cast) and the
#          R104 package.blood ffi.symbols allowlist carries the new symbol;
#          they are NOT compiled on this macOS arm64 machine (the standing
#          cross-platform gap).
#          ARC C PART 18 (remaining binary-stage uv1 compositions): SECTION BW
#          witnesses the two LANDED compositions of the shader arc's TIER-1
#          post-R143 item - the TRANSPARENT stage (fs_mesh_alpha: blend +
#          depth-write-off over the gated base sample) and the MRT stage (fs_mrt:
#          TWO color targets, target-0 albedo via the gated base sample) - each
#          a lazy stride-60 variant SHARING the part-14 uv1 resources (the 16-
#          entry layout g_3d_uv1_blay / bind group g_3d_uvbg / stride-60 vertex
#          buffer g_3d_uvbuf / UvcU uniform g_3d_uvcub via nh3d_uv1_ensure ->
#          site 15, ZERO new capture sites; the MRT-uv1 ensure ALSO routes
#          through nh3d_mrt_ensure for the auxiliary texture lifecycle). The
#          P0 probe (standalone real-Metal program, deleted after landing)
#          verified ALL FIVE target stages on vendored wgpu-native v29: ALPHA +
#          MRT FEASIBLE-LANDED (pixel oracles EXACT: blended BLUE-via-uv1 over
#          a known dst; c0 = BLUE-via-uv1 at ambient 1.0 over an all-lit map;
#          c1 normal-debug INVARIANT); PCF + CASCADE MECHANICALLY FEASIBLE-
#          DEFERRED (their extra uniforms PCFP/CascU have NO home in the shared
#          16-entry layout - a dedicated layout would JOIN the resize rebuild as
#          NEW capture sites across three paths; the probe verified the dedicated
#          shapes end-to-end as the re-entry path); USER CONTRACT-BLOCKED (the
#          engine cannot inject gated semantics into user-authored fragments;
#          the uv1 layout's MatU@5/BiasU@6 swap vs the user prelude's main order
#          is the binding-order silent-wrong class). Limits re-measured:
#          maxInterStageShaderVariables 16 >= 11 components; maxVertexAttributes
#          16 >= 6; maxVertexBufferArrayStride 2048 >= 60; maxColorAttachments
#          8 >= 2. ERROR CLASSES recorded: a queue-write target needs COPY_DST
#          alongside COPY_SRC (the R142 finding RE-CONFIRMED by the probe's own
#          first run - a zeroed atlas made the gated sample return alpha 0 ->
#          ea=0 invisible); a render-pass color-attachment array declared INSIDE
#          an if-block dangles by BeginRenderPass (the MRT two-target panic -
#          hoist the array). BW witnesses: BWA1 DEFAULT (base OFF -> the split
#          path's standing transparent variant samples uv0 -> (178,50,50) EXACT
#          parity-safe canvas composite); BWA2 DISCRIMINATION (base ON -> the
#          ALPHA-uv1 composition samples uv1 -> (50,50,178) EXACTLY; differs);
#          BWA3 MESH-GATE INERT (twin + base ON -> white-literal INERT ->
#          (178,178,178) EXACTLY, NEVER a uv0 landing); BWA4 DETERMINISM (twin
#          canvas+fg pairs identical + equal to BWA2); BWA5 DEFERRED-STAGE
#          FALL-THROUGH (PCF ON + base ON -> the binuv1 fall-through VERBATIM:
#          RAW BLUE (0,0,255) - NO blend proves the deferred stage did NOT
#          compose); BWA6 MRT-OVER-ALPHA PRECEDENCE (MRT ON + alpha 0.5 -> the
#          mrt-uv1 composition wins: target 0 = BLUE EXACTLY); BWM1 MRT
#          DISCRIMINATION (ambient 1.0 over the all-lit map -> target 0 = uv1
#          BLUE EXACTLY; target 1 = the raw normal (0,0,1) EXACTLY); BWM2 MRT
#          GATE-INERTNESS + AUX-INVARIANCE (twin -> target 0 = white EXACTLY;
#          target 1 BYTE-IDENTICAL across the gate state); BWM3 terminal hygiene
#          + error counter unchanged. TEETH (mutate-fire-revert, recorded):
#          route the alpha-uv1 base sample to uv0 -> BWA2 fires; drop the
#          white-literal INERT default -> BWA3 fires; make the MRT aux depend on
#          the base flag -> BWM1+BWM2 fire; restore -> green. WIN/LINUX STATUS:
#          NO new public symbols (every new function/static; the routing is
#          internal to nh3d_draw_mesh_uv1) - NO per-host replication and NO
#          ffi.symbols allowlist change (the R102/R104 audits are vacuous, the
#          part-17 finding generalized); render3d_common.c compiles per-host
#          from the shared source - PATTERN-VERIFIED against the file's own
#          compiled siblings, NOT compiled on this macOS arm64 machine (the
#          standing cross-platform gap).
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
#include <stdlib.h>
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
// Round 107 GPU-lane PBR wrappers.
extern int nh3d_set_material_3d(float ar, float ag, float ab, float metallic, float roughness);
extern int nh3d_set_material_pbr_3d(int enabled);
// Round 112 GPU-lane EMISSION (closes the R108 PBR-arc residual - the
// mat_shade_pbr:199 "+emission convention" made reachable GPU-side).
extern int nh3d_set_material_emission_3d(float er, float eg, float eb);
// Round 134 GPU-lane UNLIT flag (the import arc's crossover - the KHR
// material flag consumed by BOTH main-pipeline fragment stages).
extern int nh3d_set_material_unlit_3d(int enabled);
extern int nh3d_set_material_alpha_3d(float alpha);
// Arc C part 11 (slot textures): the GPU-lane slot-texture setters (wrappers;
// the NULL-host core forms below for the refusal tests only - the
// cast-compatible core declaration pattern).
extern int nh3d_set_material_occ_strength_3d(float strength);
// Arc C part 12: the GPU TANGENT-lane draw entry + the NRM scale setter.
extern int nh_draw_mesh_tan_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                               const float *view_proj, const float *light, float ambient, int clear_first);
extern int nh3d_set_material_nrm_scale_3d(float scale);
extern int nh3d_set_slot_texture_3d(int kind, const uint8_t *px, int w, int h);
extern int nh3d_clear_slot_texture_3d(int kind);
// Arc C part 13: the GPU-lane SAMPLER setters (per-texture sampler objects
// from the stored glTF enums; the core lives in render3d_common.c).
extern int nh3d_set_atlas_sampler_3d(int wrap_s, int wrap_t, int min_filter, int mag_filter);
extern int nh3d_clear_atlas_sampler_3d(void);
extern int nh3d_set_slot_sampler_3d(int kind, int wrap_s, int wrap_t, int min_filter, int mag_filter);
extern int nh3d_clear_slot_sampler_3d(int kind);
// Round-136 (Arc C part 10): the SKINNING-lane texture-gate setter (wrapper +
// NULL-host core form for the refusal test only - the cast-compatible core
// declaration pattern above).
extern int nh3d_set_skin_texture_3d(int enabled);
extern int nh3d_set_skin_texture(const void *h, int enabled);
// Round 107: CORE entries for the NULL-host refusal test only (cast-compatible
// declarations - the real parameters are const Nh3dHost*; NULL passes cleanly
// at the ABI level and the core refuses BEFORE any dereference; the harness
// never calls these with a real host pointer).
extern int nh3d_set_material(const void *h, float ar, float ag, float ab, float metallic, float roughness);
extern int nh3d_set_material_pbr(const void *h, int enabled);
extern int nh3d_set_material_emission(const void *h, float er, float eg, float eb);
extern int nh3d_set_material_unlit(const void *h, int enabled);
extern int nh3d_set_material_alpha(const void *h, float alpha);
// Arc C part 11: core forms for the NULL-host refusal tests only (the
// cast-compatible pattern above; the real parameters are const Nh3dHost* /
// uint32_t dimensions - NULL passes cleanly at the ABI level and the core
// refuses BEFORE any dereference).
extern int nh3d_set_slot_texture(const void *h, int kind, const uint8_t *px, uint32_t w, uint32_t hgt);
extern int nh3d_clear_slot_texture(const void *h, int kind);
extern int nh3d_set_material_occ_strength(const void *h, float strength);
extern int nh3d_set_material_nrm_scale(const void *h, float scale);
// Arc C part 13: the core sampler entries (NULL-host refusal tests; the
// wrappers above refuse BEFORE any dereference).
extern int nh3d_set_atlas_sampler(const void *h, int wrap_s, int wrap_t, int min_filter, int mag_filter);
extern int nh3d_clear_atlas_sampler(const void *h);
extern int nh3d_set_slot_sampler(const void *h, int kind, int wrap_s, int wrap_t, int min_filter, int mag_filter);
extern int nh3d_clear_slot_sampler(const void *h, int kind);
// Arc C part 14 (GPU multi-UV): the MULTI-UV-lane draw entry + the per-slot-kind
// UV1 routing setter (wrappers; the core form below for the NULL-host refusal
// test only - the cast-compatible pattern above).
extern int nh_draw_mesh_uv1_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                               const float *view_proj, const float *light, float ambient, int clear_first);
extern int nh3d_set_slot_uv1_3d(int kind, int on);
extern int nh3d_set_slot_uv1(const void *h, int kind, int on);
// Arc C part 16 (baseColor texCoord routing): the base_tex_uv1 setter
// (wrapper; the core form below for the NULL-host refusal test only - the
// cast-compatible pattern above).
extern int nh3d_set_material_base_tex_uv1_3d(int on);
extern int nh3d_set_material_base_tex_uv1(const void *h, int on);
// Arc C deepening part 22 (W3 closure - texCoord-0 base sampling): the
// base-texture-presence setter for the texCoord-0 third state (wrapper; the
// core form below for the NULL-host refusal test only - the cast-compatible
// pattern above).
extern int nh3d_set_material_base_tex0_3d(int on);
extern int nh3d_set_material_base_tex0(const void *h, int on);
// Round 108 multi-light shadow slots: the indexed wrapper surface (slot 0 =
// the former singleton; out-of-range slots refuse closed C-side).
extern int nh3d_shadow_set_light_at_3d(const float *dir, int slot);
extern int nh3d_shadow_set_volume_at_3d(float half_extent, float z_near, float z_far, int slot);
extern int nh3d_shadow_set_bias_at_3d(float bias, int slot);
extern int nh3d_shadow_set_eye_dist_at_3d(float dist, int slot);
extern int nh3d_shadow_render_at_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                    const uint64_t *vert_off, const uint64_t *vert_n,
                                    const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                    int clear_first, int slot);
extern int nh3d_shadow_readback_at_3d(float *out, uint64_t max_samples, int slot);
extern int nh3d_shadow_viz_at_3d(const float *probes, uint64_t nprobes, const float *view_proj, int slot);
extern int nh3d_shadow_viz_pcf_at_3d(const float *probes, uint64_t nprobes, const float *view_proj, float radius, int slot);
extern int nh3d_draw_mesh_list_at_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                     const uint64_t *vert_off, const uint64_t *vert_n,
                                     const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                     const float *view_proj, const float *light, float ambient,
                                     int clear_first, int light_slot);
// Round 109 GPU-lane cascades: the cascade wrapper surface (slot 0 = the
// former singleton; out-of-range slots/ranges refuse closed C-side).
extern int nh3d_shadow_set_cascade_3d(int enabled, float blend);
extern int nh3d_shadow_set_cascade_at_3d(int enabled, float blend, int slot);
extern int nh3d_shadow_cascade_render_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                         const uint64_t *vert_off, const uint64_t *vert_n,
                                         const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                         int clear_first);
extern int nh3d_shadow_cascade_render_at_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                            const uint64_t *vert_off, const uint64_t *vert_n,
                                            const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                            int clear_first, int slot);
extern int nh3d_shadow_cascade_readback_3d(float *out, uint64_t max_samples, int range);
extern int nh3d_shadow_cascade_readback_at_3d(float *out, uint64_t max_samples, int slot, int range);
// Arc C user-editable shaders: the user-shader surface + the engine-wide
// uncaptured-error counter (the Phase-0 fail-closed gate signal; exported by
// render3d_common.c - the harness reads it to prove the capture fired and the
// latch froze it).
extern int nh3d_set_user_shader_3d(const uint8_t *src, uint64_t len);
extern int nh3d_use_user_shader_3d(int enabled);
// Arc C MRT deepening: the two-target knob + the auxiliary-target readback
// (COUNT form: bytes written >0, or 0 = refusal/failure). Hand-declared like
// every other host extern in this harness (no header include).
extern int nh3d_use_mrt_3d(int enabled);
extern int nh3d_mrt_readback_3d(uint8_t *out, uint64_t max_bytes);
extern int nh3d_error_gen(void);
// Arc C compute deepening: the GPU-compute lane's witnessed-capability entry
// (0 = success, 1 = refusal/failure; out[0..n) receives the transformed
// samples). Hand-declared like every other host extern in this harness (no
// header include).
extern int nh3d_compute_transform_3d(const float *in, uint64_t n, float *out);
// CORE entry for the NULL-host refusal test only (cast-compatible declaration -
// the real parameter is const Nh3dHost*; NULL passes cleanly at the ABI level
// and the core refuses BEFORE any dereference; the harness never calls this with
// a real host pointer - the same discipline as the round-107 material externs).
extern int nh3d_compute_transform(const void *h, const float *in, uint64_t n, float *out);
// Arc C compute+render interop (deepening part 2): the bridge entry (dispatch +
// CopyBufferToTexture into the modulation texture; 0 = success, 1 =
// refusal/failure) + the full-screen view-render consumer. Hand-declared like
// every other host extern in this harness (no header include).
extern int nh3d_compute_to_texture_3d(const float *in, uint64_t n);
extern int nh3d_compute_view_render_3d(int clear_first);
// CORE entry for the NULL-host refusal test only (same cast-compatible
// discipline as nh3d_compute_transform above).
extern int nh3d_compute_to_texture(const void *h, const float *in, uint64_t n);
extern int nh3d_compute_view_render(const void *h, int clear_first);
// Arc C stateful particles (deepening part 3): the particle-lane surface
// (seed/step/readback/bridge/view). Hand-declared like every other host extern
// in this harness (no header include).
extern int nh3d_compute_particles_seed_3d(const float *pos, const float *vel, uint64_t n);
extern int nh3d_compute_particles_step_3d(float dt, float gx, float gy, float bounds);
extern int nh3d_compute_particles_readback_3d(float *out, uint64_t max_f32);
extern int nh3d_compute_particles_to_texture_3d(uint64_t n);
extern int nh3d_compute_particles_view_render_3d(uint64_t n, int clear_first);
// CORE entries for the NULL-host refusal tests only (cast-compatible
// declarations - the real parameters are const Nh3dHost*; NULL passes cleanly
// at the ABI level and the core refuses BEFORE any dereference; the harness
// never calls these with a real host pointer - the same discipline as the
// round-107 material externs).
extern int nh3d_compute_particles_seed(const void *h, const float *pos, const float *vel, uint64_t n);
extern int nh3d_compute_particles_step(const void *h, float dt, float gx, float gy, float bounds);
extern int nh3d_compute_particles_readback(const void *h, float *out, uint64_t max_f32);
extern int nh3d_compute_particles_to_texture(const void *h, uint64_t n);
extern int nh3d_compute_particles_view_render(const void *h, uint64_t n, int clear_first);
// Arc C part 4 (tiled particle field pass + indirect dispatch): the part-4
// surface (cover / cover-view / step-indirect). Hand-declared like every other
// host extern in this harness (no header include).
extern int nh3d_compute_particles_cover_3d(void);
extern int nh3d_compute_particles_cover_view_render_3d(int clear_first);
extern int nh3d_compute_particles_step_indirect_3d(float dt, float gx, float gy, float bounds);
// CORE entries for the NULL-host refusal tests only (cast-compatible
// declarations - the real parameters are const Nh3dHost*; NULL passes cleanly
// at the ABI level and the core refuses BEFORE any dereference; the same
// discipline as the particle core externs above).
extern int nh3d_compute_particles_cover(const void *h);
extern int nh3d_compute_particles_cover_view_render(const void *h, int clear_first);
extern int nh3d_compute_particles_step_indirect(const void *h, float dt, float gx, float gy, float bounds);
// Arc C part 5 (GPU skinning consumer): the part-5 surface (setup / pose /
// readback / render). Hand-declared like every other host extern in this
// harness (no header include).
extern int nh3d_compute_skin_setup_3d(const float *verts, uint64_t nv, const float *attrs,
                                      const float *invbind, uint64_t ninv,
                                      const uint16_t *idx, uint64_t ni);
extern int nh3d_compute_skin_pose_3d(const float *poses, uint64_t njoints);
extern int nh3d_compute_skin_readback_3d(float *out, uint64_t max_f32);
extern int nh3d_compute_skin_render_3d(const float *vp, const float *color,
                                       const float *light, float ambient, int clear_first);
// CORE entries for the NULL-host refusal tests only (cast-compatible
// declarations - the real parameters are const Nh3dHost*; NULL passes cleanly
// at the ABI level and the core refuses BEFORE any dereference; the same
// discipline as the particle core externs above).
extern int nh3d_compute_skin_setup(const void *h, const float *verts, uint64_t nv,
                                   const float *attrs, const float *invbind, uint64_t ninv,
                                   const uint16_t *idx, uint64_t ni);
extern int nh3d_compute_skin_pose(const void *h, const float *poses, uint64_t njoints);
extern int nh3d_compute_skin_readback(const void *h, float *out, uint64_t max_f32);
extern int nh3d_compute_skin_render(const void *h, const float *vp, const float *color,
                                    const float *light, float ambient, int clear_first);
// Mirrors NH3D_USER_SHADER_MAX (render3d_common.h) - the harness declares its
// externs by hand (no header include), so the cap constant is mirrored here.
#define NH3D_USER_SHADER_MAX_LOCAL 65536u
// Mirrors NH3D_COMPUTE_MAX_ELEMS (render3d_common.h) - same hand-declaration
// discipline as the user-shader cap above.
#define NH3D_COMPUTE_MAX_ELEMS_LOCAL 65536u
// Mirrors NH3D_PARTICLE_MAX (render3d_common.h) - same hand-declaration
// discipline as the compute cap above.
#define NH3D_PARTICLE_MAX_LOCAL 32768u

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

// ---- Round-107 GPU-lane PBR helpers (section Q) -----------------------------
// Matrix ports mirroring runtime/math3d.blood (column-major), the pbr_shade
// oracle port, and UNORM byte helpers for the cross-lane parity battery.

/// Port of runtime/math3d.blood mat4_look_at (same column-major layout: rows
/// s, u, -f with the documented translation).
static void q_look_at(float *o, float ex, float ey, float ez,
                      float tx, float ty, float tz,
                      float ux, float uy, float uz) {
    float fx = tx - ex, fy = ty - ey, fz = tz - ez;
    float fl = sqrtf(fx * fx + fy * fy + fz * fz);
    fx /= fl; fy /= fl; fz /= fl;
    float sx = fy * uz - fz * uy, sy = fz * ux - fx * uz, sz = fx * uy - fy * ux;
    float sl = sqrtf(sx * sx + sy * sy + sz * sz);
    sx /= sl; sy /= sl; sz /= sl;
    float vx = sy * fz - sz * fy, vy = sz * fx - sx * fz, vz = sx * fy - sy * fx;
    o[0] = sx;  o[4] = sy;  o[8] = sz;   o[12] = -(sx * ex + sy * ey + sz * ez);
    o[1] = vx;  o[5] = vy;  o[9] = vz;   o[13] = -(vx * ex + vy * ey + vz * ez);
    o[2] = -fx; o[6] = -fy; o[10] = -fz; o[14] = (fx * ex + fy * ey + fz * ez);
    o[3] = 0;   o[7] = 0;   o[11] = 0;   o[15] = 1;
}

/// Port of runtime/math3d.blood mat4_mul (out = a * b, b applied first).
static void q_m4mul(float *o, const float *a, const float *b) {
    for (int c = 0; c < 4; c++)
        for (int r = 0; r < 4; r++) {
            float s = 0;
            for (int k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k];
            o[c * 4 + r] = s;
        }
}

/// Port of runtime/math3d.blood mat4_rot_y (column-major rotation about +Y;
/// layout VERBATIM from the engine: [c,0,-s,0, 0,1,0,0, s,0,c,0, 0,0,0,1]).
static void q_rot_y(float *o, float rad) {
    float c = cosf(rad), s = sinf(rad);
    memset(o, 0, 16 * sizeof(float));
    o[0] = c;   o[2] = -s;
    o[5] = 1;
    o[8] = s;   o[10] = c;
    o[15] = 1;
}

/// Clamp a value into [0,1] (the UNORM store domain).
static float q_clamp01(float v) {
    return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
}

/// Expected UNORM8 byte for an f32 shading output (round-half-away; Metal's
/// unorm conversion may differ by one at exact .5 boundaries - every comparison
/// carries the +-1 tolerance, the R102 fog oracle technique).
static int q_unorm_byte(float v) {
    return (int)lroundf(q_clamp01(v) * 255.0f);
}

/// INDEPENDENT closed-form port of runtime/material.blood pbr_shade (:119-185)
/// - the cross-lane parity oracle (R100/R102/R103 precedent: the harness
/// carries an independent port of the CPU-lane model). SELF-PINNED in section
/// Q0 against pbr_tests.blood's hand-computed constants BEFORE any GPU
/// comparison trusts it. LIGHT BUNDLING (deviation W6): the GPU lane uses the
/// per-draw light uniform for BOTH kernel roles (light_dir = normalize(light),
/// light_color = light RAW - mirroring fb_draw_mesh_3d_sw_pbr's
/// pbr_shade(..., vd, ln, light, ...) call shape), so parity calls pass
/// light_color = the raw light vector, NOT white. The kernel body mirrors
/// material.blood line-for-line (guards, clamp order, op order included).
static void pbr_oracle(float br, float bg, float bb,
                       float nx, float ny, float nz,
                       float vx, float vy, float vz,
                       float lx, float ly, float lz,
                       float lcr, float lcgc, float lcb,
                       float metallic, float roughness,
                       float out[3]) {
    // Coefficient clamp - material.blood:121-122.
    float m = metallic < 0.0f ? 0.0f : (metallic > 1.0f ? 1.0f : metallic);
    float r = roughness < 0.0f ? 0.0f : (roughness > 1.0f ? 1.0f : roughness);
    // Degenerate-input guard BEFORE normalizing - :126-128.
    float nl = sqrtf(nx * nx + ny * ny + nz * nz);
    float vl = sqrtf(vx * vx + vy * vy + vz * vz);
    float ll = sqrtf(lx * lx + ly * ly + lz * lz);
    if (nl <= 0.0f || vl <= 0.0f || ll <= 0.0f) {
        out[0] = br; out[1] = bg; out[2] = bb; return;
    }
    nx /= nl; ny /= nl; nz /= nl;
    vx /= vl; vy /= vl; vz /= vl;
    lx /= ll; ly /= ll; lz /= ll;
    float nol = nx * lx + ny * ly + nz * lz;
    float nov = nx * vx + ny * vy + nz * vz;
    // Facing guard - :136.
    if (nol <= 0.0f || nov <= 0.0f) { out[0] = 0.0f; out[1] = 0.0f; out[2] = 0.0f; return; }
    // H = normalize(V+L) + the V==-L defense - :137-143.
    float hx = vx + lx, hy = vy + ly, hz = vz + lz;
    float hl = sqrtf(hx * hx + hy * hy + hz * hz);
    if (hl == 0.0f) {
        float d0 = br * ((1.0f - m) * nol);
        float d1 = bg * ((1.0f - m) * nol);
        float d2 = bb * ((1.0f - m) * nol);
        out[0] = d0 * lcr; out[1] = d1 * lcgc; out[2] = d2 * lcb; return;
    }
    hx /= hl; hy /= hl; hz /= hl;
    float noh = nx * hx + ny * hy + nz * hz;
    float voh = vx * hx + vy * hy + vz * hz;
    // Cosine clamps - :148-151.
    float nohc = noh < 0.0f ? 0.0f : (noh > 1.0f ? 1.0f : noh);
    float vohc = voh < 0.0f ? 0.0f : (voh > 1.0f ? 1.0f : voh);
    float nolc = nol < 0.0f ? 0.0f : (nol > 1.0f ? 1.0f : nol);
    float novc = nov < 0.0f ? 0.0f : (nov > 1.0f ? 1.0f : nov);
    float a = r * r;
    float a2 = a * a;
    // D: GGX/Trowbridge-Reitz + mirror-delta fallback - :152-158.
    float den = nohc * nohc * (a2 - 1.0f) + 1.0f;
    if (den <= 0.0f) { out[0] = br; out[1] = bg; out[2] = bb; return; }
    float PI = 3.14159265f;
    float d_ggx = a2 / (PI * den * den);
    // G: separable exact Smith-GGX masking - :161-163.
    float gl = (2.0f * nolc) / (nolc + sqrtf(a2 + (1.0f - a2) * nolc * nolc));
    float gv = (2.0f * novc) / (novc + sqrtf(a2 + (1.0f - a2) * novc * novc));
    float g = gl * gv;
    // F: Schlick Fresnel, F0 = mix(0.04, albedo, metallic) - :165-172.
    float u = 1.0f - vohc;
    float u5 = u * u * u * u * u;
    float f0r = 0.04f * (1.0f - m) + br * m;
    float f0g = 0.04f * (1.0f - m) + bg * m;
    float f0b = 0.04f * (1.0f - m) + bb * m;
    float fr = f0r + (1.0f - f0r) * u5;
    float fg = f0g + (1.0f - f0g) * u5;
    float fb = f0b + (1.0f - f0b) * u5;
    // Diffuse (house Lambert convention) - :174-177.
    float kd = (1.0f - m) * nolc;
    float dr = br * kd * lcr;
    float dg = bg * kd * lcgc;
    float db = bb * kd * lcb;
    // Specular: D*G*F/(4 N.L N.V) - :180-183.
    float inv = 1.0f / (4.0f * nolc * novc);
    float sr = d_ggx * g * fr * inv * lcr;
    float sg = d_ggx * g * fg * inv * lcgc;
    float sb = d_ggx * g * fb * inv * lcb;
    out[0] = dr + sr; out[1] = dg + sg; out[2] = db + sb;
}

// ---- Arc C part 12: TBN oracle (section TG) ---------------------------------
// The R137-mirrored TBN construction (sw3d.blood fb_draw_mesh_3d_sw_pbr_mat
// :993-1048, mirrored GPU-side by fs_mesh_pbr_tbn) as a closed-form C oracle:
// N_hat = normalize(N); Gram-Schmidt T' = T - N(N.T) with the tt <= 1e-12
// degenerate guard -> geometric fallback; B' = cross(N_hat, T') x sign(W);
// glTF decode t = ((2r-1)*sc, (2g-1)*sc, 2b-1); n' = normalize(T't.x +
// B't.y + N t.z) with the zero-length defense. The P0 probe verified this
// shape BYTE-EXACT against the live WGSL on real Metal (flat-blue / red-tilt /
// handedness-mirror / degenerate-fallback oracles all d=(0,0,0)). Scene-fixed
// inputs: N = (0,0,1), T = (1,0,0) (the TG quad's U axis). tr/tg/tb are the
// texel channels as f32 in [0,1]; hnd the interpolated handedness; sc the
// nrm_scale; the output is the perturbed shading normal.
static void tg_tbn(float tr, float tg_, float tb, float hnd, float sc,
                   float *onx, float *ony, float *onz) {
    float nhx = 0.0f, nhy = 0.0f, nhz = 1.0f;   // normalize((0,0,1)) exact
    float tx = 1.0f, ty = 0.0f, tz = 0.0f;
    float dnt = nhx * tx + nhy * ty + nhz * tz;
    float tpx = tx - nhx * dnt, tpy = ty - nhy * dnt, tpz = tz - nhz * dnt;
    float tt = tpx * tpx + tpy * tpy + tpz * tpz;
    *onx = 0.0f; *ony = 0.0f; *onz = 1.0f;      // the geometric fallback default
    if (tt > 1.0e-12f) {
        float tl = sqrtf(tpx * tpx + tpy * tpy + tpz * tpz);
        float thx = tpx / tl, thy = tpy / tl, thz = tpz / tl;
        float hs = (hnd < 0.0f) ? -1.0f : 1.0f;
        float bhx = (nhy * thz - nhz * thy) * hs;
        float bhy = (nhz * thx - nhx * thz) * hs;
        float bhz = (nhx * thy - nhy * thx) * hs;
        float trx = (2.0f * tr - 1.0f) * sc;
        float trv = (2.0f * tg_ - 1.0f) * sc;
        float trw = (2.0f * tb - 1.0f);
        float npx = thx * trx + bhx * trv + nhx * trw;
        float npy = thy * trx + bhy * trv + nhy * trw;
        float npz = thz * trx + bhz * trv + nhz * trw;
        float npl = npx * npx + npy * npy + npz * npz;
        if (npl > 0.0f) {
            float npl2 = sqrtf(npl);
            *onx = npx / npl2; *ony = npy / npl2; *onz = npz / npl2;
        }
    }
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

// ---- Round-108 multi-light oracles (section R) --------------------------------
// The fixed-light oracles above stay untouched for the pre-existing legs. The
// TEXEL mapping parameterized by BOTH the light direction and the resolution:
// same s/u light-space basis as sh_texel_v/sh_texel_r (s = normalize(cross(-L,
// +Y)), u = cross(s, -L)), uv flip as above, texel = floor(uv * res). The
// expected DEPTH is resolution-independent (sh_expected_depth_v serves it).
static int sh_texel_lv(const float *L, int res, float px, float py, float pz) {
    float Ln[3];
    float ln = sqrtf(L[0] * L[0] + L[1] * L[1] + L[2] * L[2]);
    Ln[0] = L[0] / ln; Ln[1] = L[1] / ln; Ln[2] = L[2] / ln;
    float ex = Ln[0] * 24.0f, ey = Ln[1] * 24.0f, ez = Ln[2] * 24.0f;
    float fx = -Ln[0], fy = -Ln[1], fz = -Ln[2];   // f = normalize(origin - eye) = -L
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

// ---- Round-109 cascade oracles (section S) -----------------------------------
// Mirror of NH3D_CASCADE_BLEND_DEF (render3d_common.h) - the harness carries
// its own copies of the host constants (the SH_LX precedent).
#define S_CASCADE_BLEND_DEF 0.5f
// The fixed-light oracles above stay untouched for the pre-existing legs. The
// cascade oracles parameterize the RANGE's band-extended z-mapping: range 0's
// map spans [zn, mid + band] -> NDC-z [0, 1], range 1 spans [mid - band, far]
// (the OVERLAP extension that keeps both maps meaningful across the blend
// band). The split formula is the CPU-lane precedent (runtime/shadow_cascade.blood
// cascade_split_distances, n = 2) ported independently here; the band half-width
// = 0.05 * min(span0, span1) mirrors NH3D_CASCADE_BLEND_FRAC.
static float s_casc_mid(float zn, float zf, float b) {
    float uni = zn + (zf - zn) * 0.5f;
    float lg = (zn > 0.0f) ? zn * sqrtf(zf / zn) : 0.0f;
    return uni + (lg - uni) * b;
}
static float s_casc_band(float zn, float zf, float b) {
    float m = s_casc_mid(zn, zf, b);
    float s0 = m - zn, s1 = zf - m;
    return 0.05f * ((s0 < s1) ? s0 : s1);
}
// Light-space xy of a world point (the SAME s/u basis as sh_texel_lv:
// s = normalize(cross(-L, +Y)), u = cross(s, -L), eye at L*24).
static void s_light_xy(const float *L, float px, float py, float pz, float *lx, float *ly) {
    float Ln[3];
    float ln = sqrtf(L[0] * L[0] + L[1] * L[1] + L[2] * L[2]);
    Ln[0] = L[0] / ln; Ln[1] = L[1] / ln; Ln[2] = L[2] / ln;
    float ex = Ln[0] * 24.0f, ey = Ln[1] * 24.0f, ez = Ln[2] * 24.0f;
    float fx = -Ln[0], fy = -Ln[1], fz = -Ln[2];
    float sx = -fz, sz = fx;
    float sn = sqrtf(sx * sx + sz * sz); sx /= sn; sz /= sn;
    float ux = -sz * fy, uy = sz * fx - sx * fz, uz = sx * fy;
    float dx = px - ex, dy = py - ey, dz = pz - ez;
    *lx = dx * sx + dz * sz;
    *ly = dx * ux + dy * uy + dz * uz;
}
// The S section's shared vp/light (set once in S1; the pixel-exact oracle reads
// them - declared before its consumers below).
static float vp_global[16];
static float L_global[3];
// The PIXEL-EXACT factor oracle (the probe-validated chain): the fragment's
// lsp interpolant is SCREEN-SPACE AFFINE while the world->screen mapping is
// perspective, so the oracle reproduces the fragment's OWN inputs - pixel
// center -> screen-space barycentrics within the receiver's triangle -> affine
// interpolation of the VERTEX lsp values (closed-form from the light convention
// under the FULL-RANGE [zn, zf] mapping) -> vd/su/texel -> the branch logic ->
// expected factor from the map arrays. On the planar receiver this equals the
// pixel-center world-point value (barycentric identity - probe-verified), but
// computing it through the vertex interpolants keeps the oracle faithful to the
// GPU's exact input chain. The receiver triangle model: quad (0,0,-6) hs 2.5,
// vertices (-2.5,-2.5), (2.5,-2.5), (2.5,2.5), (-2.5,2.5) at z=-6, triangles
// (v0,v1,v2) + (v0,v2,v3).
static float s_recv_lsp[4][3];
static float s_recv_scr[4][2];
static int s_recv_init_done = 0;
static void s_recv_init(const float *vp, const float *Lraw, float zn, float zf) {
    if (s_recv_init_done) return;
    // NORMALIZE the light first: L_global carries the raw rational form
    // (0.25, 0.25, 1.0 - |L| = 1.0607) and the convention's oracles take
    // PRE-normalized vectors (the sh_* helpers' rLn precedent; the standalone
    // probe's matrix-based vertex lsp was immune because viewproj_band
    // normalizes internally - the closed-form port here must not forget it).
    float L[3];
    float ln = sqrtf(Lraw[0] * Lraw[0] + Lraw[1] * Lraw[1] + Lraw[2] * Lraw[2]);
    L[0] = Lraw[0] / ln; L[1] = Lraw[1] / ln; L[2] = Lraw[2] / ln;
    float vx[4] = { -2.5f, 2.5f, 2.5f, -2.5f };
    float vy[4] = { -2.5f, -2.5f, 2.5f, 2.5f };
    for (int k = 0; k < 4; k++) {
        float lx, ly;
        s_light_xy(L, vx[k], vy[k], -6.0f, &lx, &ly);
        float vd = 24.0f - (vx[k] * L[0] + vy[k] * L[1] + (-6.0f) * L[2]);
        s_recv_lsp[k][0] = lx / 8.0f;
        s_recv_lsp[k][1] = ly / 8.0f;
        s_recv_lsp[k][2] = (vd - zn) / (zf - zn);
        float sc[4];
        sc[0] = vp[0] * vx[k] + vp[4] * vy[k] + vp[8] * (-6.0f) + vp[12];
        sc[1] = vp[1] * vx[k] + vp[5] * vy[k] + vp[9] * (-6.0f) + vp[13];
        sc[2] = vp[2] * vx[k] + vp[6] * vy[k] + vp[10] * (-6.0f) + vp[14];
        sc[3] = vp[3] * vx[k] + vp[7] * vy[k] + vp[11] * (-6.0f) + vp[15];
        float nx = sc[0] / sc[3];
        float ny = sc[1] / sc[3];
        s_recv_scr[k][0] = (nx * 0.5f + 0.5f) * (float)W;
        s_recv_scr[k][1] = (0.5f - ny * 0.5f) * (float)H;
    }
    s_recv_init_done = 1;
}
// Expected factor at pixel (px,py) from the 512^2 map arrays (the seam scan
// runs at 512 only; the resize leg uses the R3-style resolution-independent
// witnesses instead).
static float s_pixel_expect_sh(int px, int py, const float *dr0, const float *dr1,
                               float zn, float zf, float mid, float band, float *out_vd) {
    s_recv_init(vp_global, L_global, zn, zf);
    float pcx = (float)px + 0.5f, pcy = (float)py + 0.5f;
    // Barycentrics for triangle (v0, v1, v2) in screen space.
    float ax = s_recv_scr[0][0], ay = s_recv_scr[0][1];
    float bx = s_recv_scr[1][0], by = s_recv_scr[1][1];
    float cx = s_recv_scr[2][0], cy = s_recv_scr[2][1];
    float den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
    float w0 = ((by - cy) * (pcx - cx) + (cx - bx) * (pcy - cy)) / den;
    float w1 = ((cy - ay) * (pcx - cx) + (ax - cx) * (pcy - cy)) / den;
    float w2 = 1.0f - w0 - w1;
    if (w0 < -0.001f || w1 < -0.001f || w2 < -0.001f) {
        // Triangle (v0, v2, v3).
        float dx = s_recv_scr[3][0], dy = s_recv_scr[3][1];
        den = (dy - by) * (ax - dx) + (dx - bx) * (ay - dy);
        float u0 = ((dy - by) * (pcx - dx) + (dx - bx) * (pcy - dy)) / den;
        float u2 = ((by - ay) * (pcx - dx) + (ax - dx) * (pcy - dy)) / den;
        w0 = u0; w1 = 1.0f - u0 - u2; w2 = u2;
    }
    float lx = w0 * s_recv_lsp[0][0] + w1 * s_recv_lsp[1][0] + w2 * s_recv_lsp[2][0];
    float ly = w0 * s_recv_lsp[0][1] + w1 * s_recv_lsp[1][1] + w2 * s_recv_lsp[2][1];
    float lz = w0 * s_recv_lsp[0][2] + w1 * s_recv_lsp[1][2] + w2 * s_recv_lsp[2][2];
    float vd = zn + lz * (zf - zn);
    if (out_vd != NULL) *out_vd = vd;
    float su_x = lx * 0.5f + 0.5f;
    float su_y = 0.5f - ly * 0.5f;
    int tx = (int)floorf(su_x * 512.0f);
    int ty = (int)floorf(su_y * 512.0f);
    if (tx < 0) tx = 0; if (tx > 511) tx = 511;
    if (ty < 0) ty = 0; if (ty > 511) ty = 511;
    int tidx = ty * 512 + tx;
    float rz0 = (vd - zn) / (mid + band - zn);
    float rz1 = (vd - (mid - band)) / (zf - (mid - band));
    float s0 = (dr0[tidx] > rz0 - 0.002f) ? 1.0f : 0.0f;
    float s1 = (dr1[tidx] > rz1 - 0.002f) ? 1.0f : 0.0f;
    if (vd < mid - band) return s0;
    if (vd > mid + band) return s1;
    float tb = (vd - (mid - band)) / (2.0f * band);
    return s0 + (s1 - s0) * tb;
}

// Arc C part 11 (ST section): slot-texture witness fills. make_slot_bands
// fills a 256x256 RGBA image with three x-bands (A: x<32, B: 32..63,
// C: 64..95) + filler (x>=96) - the band structure matches the MA atlas's
// probe texels (18/50/82 land >= 14 texels inside their bands, so bilinear
// taps never mix bands - the R134 purity discipline). make_slot_solid fills
// one color everywhere (the white-equivalent MR shape: B=G=255 samples 1.0).
// make_slot_mr_split fills the Q-scene MR split (x<144 metal-smooth B=255/
// G=0; else dielectric-rough B=0/G=255 - the Q quad's UV footprint [0.5,
// 0.625] maps to texel x [128,160); the probes at texel ~137/~153 sit
// >= 7 texels inside their halves, taps pure).
static void make_slot_bands(uint8_t *px,
                            uint8_t ra, uint8_t ga, uint8_t ba,
                            uint8_t rb, uint8_t gb, uint8_t bb,
                            uint8_t rc, uint8_t gc, uint8_t bc,
                            uint8_t rf, uint8_t gf, uint8_t bf) {
    for (int y = 0; y < 256; y++) {
        for (int x = 0; x < 256; x++) {
            uint8_t r, g, b;
            if (x < 32) { r = ra; g = ga; b = ba; }
            else if (x < 64) { r = rb; g = gb; b = bb; }
            else if (x < 96) { r = rc; g = gc; b = bc; }
            else { r = rf; g = gf; b = bf; }
            size_t i = ((size_t)y * 256 + (size_t)x) * 4;
            px[i] = r; px[i + 1] = g; px[i + 2] = b; px[i + 3] = 255;
        }
    }
}
static void make_slot_solid(uint8_t *px, uint8_t r, uint8_t g, uint8_t b) {
    for (int y = 0; y < 256; y++) {
        for (int x = 0; x < 256; x++) {
            size_t i = ((size_t)y * 256 + (size_t)x) * 4;
            px[i] = r; px[i + 1] = g; px[i + 2] = b; px[i + 3] = 255;
        }
    }
}
static void make_slot_mr_split(uint8_t *px) {
    for (int y = 0; y < 256; y++) {
        for (int x = 0; x < 256; x++) {
            size_t i = ((size_t)y * 256 + (size_t)x) * 4;
            if (x < 144) { px[i] = 0; px[i + 1] = 0; px[i + 2] = 255; }   // metal-smooth
            else { px[i] = 0; px[i + 1] = 255; px[i + 2] = 0; }           // dielectric-rough
            px[i + 3] = 255;
        }
    }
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
    // ZPRE mode (Arc C part 4): the PRE-LANE U2 refusals need a FRESH process
    // (the full run leaves the particle lane LIVE from section Y, and the
    // pre-seed forms only exist before the first seed): cover / cover-view /
    // step-indirect BEFORE any seed refuse closed (rc 1, counter unchanged -
    // they never cover or integrate undefined state). The script runs this
    // mode as a third harness invocation after "pres".
    if (argc > 1 && strcmp(argv[1], "zpre") == 0) {
        printf("[hdcheck-zpre] pre-lane part-4 refusals\n");
        if (!nh_init_offscreen(W, H)) { printf("[hdcheck-zpre] FAIL: nh_init_offscreen\n"); return 1; }
        uint8_t patlas[256 * 256 * 4];
        make_atlas(patlas);
        if (nh_upload_atlas(patlas, 256, 256) <= 0) { printf("[hdcheck-zpre] FAIL: atlas\n"); return 1; }
        int zgen = nh3d_error_gen();
        CHECK(nh3d_compute_particles_cover_3d() == 1, "zpre: cover pre-seed refused (U2 form)");
        CHECK(nh3d_compute_particles_cover_view_render_3d(1) == 1, "zpre: cover-view pre-cover refused (U2 form)");
        CHECK(nh3d_compute_particles_step_indirect_3d(0.5f, 0.0f, 0.25f, 1.0f) == 1, "zpre: step-indirect pre-seed refused (U2 form)");
        // Arc C part 5: the skinning lane's pre-setup U2 forms (render / pose /
        // readback BEFORE any successful setup refuse closed - they never
        // expose undefined skinned content).
        static float skz_vp[16], skz_col[4], skz_pose[32], skz_out[80], skz_light[3];
        memset(skz_vp, 0, sizeof(skz_vp));
        memset(skz_col, 0, sizeof(skz_col));
        memset(skz_pose, 0, sizeof(skz_pose));
        skz_light[0] = 0.0f; skz_light[1] = 0.0f; skz_light[2] = 1.0f;
        CHECK(nh3d_compute_skin_render_3d(skz_vp, skz_col, skz_light, 1.0f, 1) == 1, "zpre: skin render pre-setup refused (U2 form)");
        CHECK(nh3d_compute_skin_pose_3d(skz_pose, 2) == 1, "zpre: skin pose pre-setup refused (U2 form)");
        CHECK(nh3d_compute_skin_readback_3d(skz_out, 80) == 0, "zpre: skin readback pre-setup refused (U2 form)");
        CHECK(nh3d_error_gen() == zgen, "zpre: refusals left the counter unchanged");
        if (g_fails != 0) { printf("[hdcheck-zpre] %d failure(s)\n", g_fails); return 1; }
        printf("[hdcheck-zpre] checks green\n");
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

    // Q. Round 107: GPU-lane PBR - CROSS-LANE PARITY battery. Runs LAST
    // (R101-R105 neutrality convention). The host lane's mesh pipeline gains an
    // OPT-IN PBR fragment variant (fs_mesh_pbr - a line-by-line WGSL port of
    // runtime/material.blood pbr_shade :119-185 wrapped in the documented
    // composition: additive ambient floor + shadow-factor multiplication). The
    // parity oracle is the INDEPENDENT C port above (pbr_oracle), SELF-PINNED
    // against pbr_tests.blood's hand-computed constants before any GPU
    // comparison trusts it; leg 4 carries the FLAGSHIP witness with the
    // engine's OWN pbr_shade. LIGHT BUNDLING (deviation W6): the GPU lane uses
    // the per-draw light uniform for BOTH kernel roles (direction normalized,
    // color RAW - fb_draw_mesh_3d_sw_pbr's call shape), so every oracle call
    // here passes light_color = the raw light vector, NOT white.
    //
    // Q0. state hygiene + oracle self-pins + baseline frame -------------------
    // Restore the shadow-light default (a successful set CLEARS the live map
    // all-lit - the documented invalidation policy - so Q's draws see factor
    // 1.0 regardless of the J/P sections' recorded content) + the bias default
    // (hygiene). Eye distance is irrelevant here (the map is all-lit).
    float qdL[3] = { 0.25f, 0.25f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(qdL) == 0, "Q0 set_light default rc (all-lit clear)");
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "Q0 set_bias default rc");
    // Oracle self-pins (pbr_tests.blood hand-computed constants - the oracle
    // must reproduce the CPU lane's PINNED values before it judges the GPU).
    float qo[3], qo2[3];
    pbr_oracle(1.0f, 1.0f, 1.0f, 0, 0, 1, 0, 0, 1, 0, 0, 1, 1, 1, 1, 1.0f, 0.5f, qo);
    CHECK(fabsf(qo[0] - 1.2732395f) < 1e-6f, "Q0 oracle pin: D-peak 4/pi (pbr_tests:16)");
    pbr_oracle(0.5f, 0.5f, 0.5f, 0, 0, 1, 0, 0, 1, 0, 0, 1, 1, 1, 1, 0.0f, 0.5f, qo);
    CHECK(fabsf(qo[0] - 0.5509296f) < 1e-6f, "Q0 oracle pin: Schlick F0=0.04 (pbr_tests:39)");
    pbr_oracle(0.2f, 0.3f, 0.4f, 0, 0, 0, 0, 0, 1, 0, 0, 1, 1, 1, 1, 0.5f, 0.5f, qo);
    CHECK(qo[0] == 0.2f && qo[1] == 0.3f && qo[2] == 0.4f, "Q0 oracle pin: zero-normal -> base (pbr_tests:81)");
    pbr_oracle(0.2f, 0.3f, 0.4f, 0, 0, 1, 0, 0, 1, 0, 0, 1, 1, 1, 1, 0.5f, 0.0f, qo);
    CHECK(qo[0] == 0.2f && qo[1] == 0.3f && qo[2] == 0.4f, "Q0 oracle pin: mirror delta -> base (pbr_tests:91)");
    pbr_oracle(0.7f, 0.2f, 0.4f, 0.3f, 0.6f, 0.7f, -0.2f, 0.4f, 0.9f, 0.5f, -0.3f, 0.8f, 1.2f, 1.1f, 0.9f, 2.0f, -1.0f, qo);
    pbr_oracle(0.7f, 0.2f, 0.4f, 0.3f, 0.6f, 0.7f, -0.2f, 0.4f, 0.9f, 0.5f, -0.3f, 0.8f, 1.2f, 1.1f, 0.9f, 1.0f, 0.0f, qo2);
    CHECK(qo[0] == qo2[0] && qo[1] == qo2[1] && qo[2] == qo2[2], "Q0 oracle pin: clamp equivalence (pbr_tests:95)");
    // Witness scene: fronto-parallel quad at z=0 spanning [-1.5,1.5]^2, normal
    // +Z (add_quad tile 4 = mid-gray atlas cell; the PBR path ignores the
    // atlas - deviation W3 - the Lambert baseline samples it). Camera on-axis
    // E=(0,0,7) looking at the origin: vp = P*V, V a pure z-translation, so
    // the analytic pixel->world mapping x = ndc_x*d*a/f holds EXACTLY and the
    // camera-position extraction has the closed form C=(0,0,7).
    static float qwv[4 * 8];
    static uint16_t qwi[6];
    add_quad(qwv, qwi, 0, 0, 0.0f, 1.5f, 4);
    const uint64_t qvo[1] = { 0 }, qwvn[1] = { 4 }, qio[1] = { 0 }, qwin[1] = { 6 };
    float qP[16], qV[16], qvp[16];
    perspective(qP, 1.0471976f, 1.0f, 0.1f, 100.0f);
    q_look_at(qV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
    q_m4mul(qvp, qP, qV);
    const float qL1[3] = { 0.1f, 0.15f, 1.0f };   // frontal RAW (spec lands near the probe at every r)
    const float qL2[3] = { 0.5f, 0.8f, 0.3f };    // oblique RAW (demo3d-style)
    const float qf = 1.0f / tanf(1.0471976f * 0.5f);
    // Baseline Lambert frame (knob OFF - the default path; neutrality target).
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q0 baseline draw rc");
    CHECK(nh_composite() == 0, "Q0 baseline composite");
    static uint8_t qbase[W * H * 4];
    CHECK(nh_copy_pixels(qbase, (size_t)(W * H * 4)) == 0, "Q0 baseline copy");
    // Scene sanity: the center pixel carries quad content, not the clear color
    // (0.012,0.012,0.024 -> bytes (3,3,6)).
    CHECK(!(qbase[(32 * 64 + 32) * 4 + 2] == 3 && qbase[(32 * 64 + 32) * 4 + 1] == 3 && qbase[(32 * 64 + 32) * 4] == 6),
          "Q0 baseline center is quad content");
    // Analytic oracle helper for the on-axis scene: world position of pixel
    // (qx,qy) on the z=0 plane, then the bundled-color oracle evaluation.
    // (Defined as a macro-free local function via a small static helper.)

    // Q1. CROSS-LANE PARITY grid: metallic {0,0.5,1} x roughness {0.1,0.5,1}
    // under TWO light configurations; albedo (0.7,0.2,0.4), ambient 0 (bare
    // kernel). Every probe byte must match the oracle's UNORM byte within +-1
    // (R102 fog oracle technique). --------------------------------------------
    CHECK(nh3d_set_material_pbr_3d(1) == 0, "Q1 enable PBR rc");
    static uint8_t qwp[W * H * 4];
    int qmaxdiff = 0;
    int qinform = 0;
    int qnp = 0;
    const float qms[3] = { 0.0f, 0.5f, 1.0f };
    const float qrs[3] = { 0.1f, 0.5f, 1.0f };
    const int qprx[2] = { 32, 28 };
    const int qpry[2] = { 32, 36 };
    for (int li = 0; li < 2; li++) {
        const float *L = (li == 0) ? qL1 : qL2;
        for (int mi = 0; mi < 3; mi++) {
            for (int ri = 0; ri < 3; ri++) {
                float m = qms[mi], r = qrs[ri];
                char qmsg[128];
                CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, m, r) == 0, "Q1 set_material rc");
                snprintf(qmsg, sizeof(qmsg), "Q1 draw rc L%d m=%.1f r=%.1f", li, m, r);
                CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, L, 0.0f, 1) == 0, qmsg);
                CHECK(nh_composite() == 0, "Q1 composite");
                CHECK(nh_copy_pixels(qwp, (size_t)(W * H * 4)) == 0, "Q1 copy");
                for (int pi = 0; pi < 2; pi++) {
                    int qx = qprx[pi], qy = qpry[pi];
                    float ndcx = 2.0f * ((float)qx + 0.5f) / 64.0f - 1.0f;
                    float ndcy = 1.0f - 2.0f * ((float)qy + 0.5f) / 64.0f;
                    float pxw = ndcx * 7.0f / qf;
                    float pyw = ndcy * 7.0f / qf;
                    float qorc[3];
                    pbr_oracle(0.7f, 0.2f, 0.4f, 0, 0, 1, -pxw, -pyw, 7.0f,
                               L[0], L[1], L[2], L[0], L[1], L[2], m, r, qorc);
                    int gi = (qy * 64 + qx) * 4;
                    int gr = qwp[gi + 2], gg = qwp[gi + 1], gb = qwp[gi];
                    int wr = q_unorm_byte(qorc[0]), wg = q_unorm_byte(qorc[1]), wb = q_unorm_byte(qorc[2]);
                    int dr = abs(gr - wr), dg = abs(gg - wg), db = abs(gb - wb);
                    if (dr > qmaxdiff) qmaxdiff = dr;
                    if (dg > qmaxdiff) qmaxdiff = dg;
                    if (db > qmaxdiff) qmaxdiff = db;
                    snprintf(qmsg, sizeof(qmsg), "Q1 parity L%d m=%.1f r=%.1f probe(%d,%d) gpu=(%d,%d,%d) cpu=(%d,%d,%d)",
                             li, m, r, qx, qy, gr, gg, gb, wr, wg, wb);
                    CHECK(dr <= 1 && dg <= 1 && db <= 1, qmsg);
                    if ((gr != 0 && gr != 255) || (gg != 0 && gg != 255) || (gb != 0 && gb != 255)) qinform++;
                    qnp++;
                    if (pi == 0) {
                        printf("[hdcheck] Q1 L%d m=%.1f r=%.1f gpu=(%d,%d,%d) cpu=(%d,%d,%d)\n",
                               li, m, r, gr, gg, gb, wr, wg, wb);
                    }
                }
            }
        }
    }
    CHECK(qmaxdiff <= 1, "Q1 grid max diff <= 1 UNORM");
    CHECK(qinform > 0, "Q1 informative probes exist (non-vacuous parity)");
    printf("[hdcheck] Q1 grid maxdiff=%d informative=%d/%d\n", qmaxdiff, qinform, qnp);

    // Q2. DEGENERATE battery (the CPU lane's pinned table mirrored; divergences
    // documented, never hidden). ------------------------------------------------
    static uint8_t qdg[W * H * 4];
    // (a) Zero-length normals -> base-color fallback (kernel :126-128 mirrored;
    //     out = base*ambient + base*sh = base at ambient 0, sh 1).
    static float qzv[4 * 8];
    memcpy(qzv, qwv, sizeof(qzv));
    for (int k = 0; k < 4; k++) { qzv[k * 8 + 3] = 0.0f; qzv[k * 8 + 4] = 0.0f; qzv[k * 8 + 5] = 0.0f; }
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "Q2a set rc");
    CHECK(nh3d_draw_mesh_list_3d(qzv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.0f, 1) == 0, "Q2a draw rc");
    CHECK(nh_composite() == 0, "Q2a composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q2a copy");
    {
        int gi = (32 * 64 + 32) * 4;
        int dr = abs((int)qdg[gi + 2] - q_unorm_byte(0.7f));
        int dg = abs((int)qdg[gi + 1] - q_unorm_byte(0.2f));
        int db = abs((int)qdg[gi] - q_unorm_byte(0.4f));
        printf("[hdcheck] Q2a zero-normal gpu=(%d,%d,%d) want_base=(%d,%d,%d)\n",
               (int)qdg[gi + 2], (int)qdg[gi + 1], (int)qdg[gi],
               q_unorm_byte(0.7f), q_unorm_byte(0.2f), q_unorm_byte(0.4f));
        CHECK(dr <= 1 && dg <= 1 && db <= 1, "Q2a zero-normal -> base color");
    }
    // (b) Zero-length light -> base-color fallback (light uniform unvalidated;
    //     the kernel guards vector lengths before normalizing).
    float qzl[3] = { 0.0f, 0.0f, 0.0f };
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qzl, 0.0f, 1) == 0, "Q2b draw rc");
    CHECK(nh_composite() == 0, "Q2b composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q2b copy");
    {
        int gi = (32 * 64 + 32) * 4;
        int dr = abs((int)qdg[gi + 2] - q_unorm_byte(0.7f));
        int dg = abs((int)qdg[gi + 1] - q_unorm_byte(0.2f));
        int db = abs((int)qdg[gi] - q_unorm_byte(0.4f));
        printf("[hdcheck] Q2b zero-light gpu=(%d,%d,%d) want_base=(%d,%d,%d)\n",
               (int)qdg[gi + 2], (int)qdg[gi + 1], (int)qdg[gi],
               q_unorm_byte(0.7f), q_unorm_byte(0.2f), q_unorm_byte(0.4f));
        CHECK(dr <= 1 && dg <= 1 && db <= 1, "Q2b zero-light -> base color");
    }
    // (c) Facing guard: light BELOW the surface (nol < 0) -> exact zero.
    float qfl[3] = { 0.0f, 0.0f, -1.0f };
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qfl, 0.0f, 1) == 0, "Q2c draw rc");
    CHECK(nh_composite() == 0, "Q2c composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q2c copy");
    {
        int gi = (32 * 64 + 32) * 4;
        printf("[hdcheck] Q2c facing-guard gpu=(%d,%d,%d) want=(0,0,0)\n",
               (int)qdg[gi + 2], (int)qdg[gi + 1], (int)qdg[gi]);
        CHECK(qdg[gi + 2] == 0 && qdg[gi + 1] == 0 && qdg[gi] == 0, "Q2c facing guard -> exact zero");
    }
    // (d) Mirror-delta SUB-ULP divergence PINNED (documented, not hidden): at
    //     r=0 near-frontal geometry the CPU lane at mathematically exact N.H==1
    //     returns base (den = 0, material.blood:156-157; pbr_tests:91-94 pins
    //     the CPU side), while the GPU lane's INTERPOLATED N.H is 1-delta
    //     (delta ~ 1e-7 from the pixel-center offset), so den > 0 and
    //     D = a2/(pi*den^2) = 0 (a2 = 0) -> DIFFUSE-ONLY result
    //     base*(1-m)*nol*lc. Pinned here for m=0.5 (expect (0,0,0.2) -> bytes
    //     (0,0,51) with light (0,0,1)) and m=0 (expect (0,0,0.4) -> (0,0,102)).
    float qml[3] = { 0.0f, 0.0f, 1.0f };
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.0f) == 0, "Q2d set rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qml, 0.0f, 1) == 0, "Q2d draw rc");
    CHECK(nh_composite() == 0, "Q2d composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q2d copy");
    {
        int gi = (32 * 64 + 32) * 4;
        int dr = abs((int)qdg[gi + 2] - 0), dg = abs((int)qdg[gi + 1] - 0), db = abs((int)qdg[gi] - q_unorm_byte(0.2f));
        printf("[hdcheck] Q2d mirror-delta m=0.5 gpu=(%d,%d,%d) want_diffuse_only=(0,0,%d)\n",
               (int)qdg[gi + 2], (int)qdg[gi + 1], (int)qdg[gi], q_unorm_byte(0.2f));
        CHECK(dr <= 1 && dg <= 1 && db <= 1, "Q2d mirror-delta m=0.5 -> diffuse-only (documented GPU divergence)");
    }
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.0f, 0.0f) == 0, "Q2e set rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qml, 0.0f, 1) == 0, "Q2e draw rc");
    CHECK(nh_composite() == 0, "Q2e composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q2e copy");
    {
        int gi = (32 * 64 + 32) * 4;
        int db = abs((int)qdg[gi] - q_unorm_byte(0.4f));
        printf("[hdcheck] Q2e mirror-delta m=0 gpu=(%d,%d,%d) want_diffuse_only=(0,0,%d)\n",
               (int)qdg[gi + 2], (int)qdg[gi + 1], (int)qdg[gi], q_unorm_byte(0.4f));
        CHECK((int)qdg[gi + 2] == 0 && (int)qdg[gi + 1] == 0 && db <= 1, "Q2e mirror-delta m=0 -> diffuse-only");
    }
    // Zero-view is UNREACHABLE on the GPU lane (V = cam - pos is zero only for
    // a fragment exactly AT the camera position); the guard exists as defense
    // mirroring the CPU table - documented, not witnessed (pbr_tests:87-88
    // keeps the CPU side pinned).

    // Q3. CLAMP EQUIVALENCES (R87 suite 2d mirror): the setter accepts finite
    // out-of-domain metallic/roughness; the shader clamps EXACTLY like
    // pbr_shade :121-122, so the frames must be BYTE-IDENTICAL. ---------------
    static uint8_t qa[W * H * 4], qb[W * H * 4];
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 2.0f, -1.0f) == 0, "Q3 set (2,-1) rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q3 draw (2,-1) rc");
    CHECK(nh_composite() == 0, "Q3 composite (2,-1)");
    CHECK(nh_copy_pixels(qa, (size_t)(W * H * 4)) == 0, "Q3 copy (2,-1)");
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 1.0f, 0.0f) == 0, "Q3 set (1,0) rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q3 draw (1,0) rc");
    CHECK(nh_composite() == 0, "Q3 composite (1,0)");
    CHECK(nh_copy_pixels(qb, (size_t)(W * H * 4)) == 0, "Q3 copy (1,0)");
    {
        int qd3 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qa[k] != qb[k]) qd3++; }
        printf("[hdcheck] Q3 clamp-equiv (2,-1)==(1,0) framediff=%d\n", qd3);
        CHECK(qd3 == 0, "Q3 clamp equivalence (m=2,r=-1) == (m=1,r=0) byte-identical");
    }
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, -1.0f, 2.0f) == 0, "Q3 set (-1,2) rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q3 draw (-1,2) rc");
    CHECK(nh_composite() == 0, "Q3 composite (-1,2)");
    CHECK(nh_copy_pixels(qa, (size_t)(W * H * 4)) == 0, "Q3 copy (-1,2)");
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.0f, 1.0f) == 0, "Q3 set (0,1) rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q3 draw (0,1) rc");
    CHECK(nh_composite() == 0, "Q3 composite (0,1)");
    CHECK(nh_copy_pixels(qb, (size_t)(W * H * 4)) == 0, "Q3 copy (0,1)");
    {
        int qd3b = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qa[k] != qb[k]) qd3b++; }
        printf("[hdcheck] Q3 clamp-equiv (-1,2)==(0,1) framediff=%d\n", qd3b);
        CHECK(qd3b == 0, "Q3 clamp equivalence (m=-1,r=2) == (m=0,r=1) byte-identical");
    }

    // Q4. AMBIENT composition witness (deviation W1, sw3d precedent):
    //     out = base*ambient + lit (shadow factor 1). ---------------------------
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.0f, 1.0f) == 0, "Q4 set rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q4 draw rc");
    CHECK(nh_composite() == 0, "Q4 composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q4 copy");
    {
        float ndcx = 2.0f * 32.5f / 64.0f - 1.0f;
        float ndcy = 1.0f - 2.0f * 32.5f / 64.0f;
        float pxw = ndcx * 7.0f / qf, pyw = ndcy * 7.0f / qf;
        float qorc[3];
        pbr_oracle(0.7f, 0.2f, 0.4f, 0, 0, 1, -pxw, -pyw, 7.0f,
                   qL2[0], qL2[1], qL2[2], qL2[0], qL2[1], qL2[2], 0.0f, 1.0f, qorc);
        int gi = (32 * 64 + 32) * 4;
        int gr = qdg[gi + 2], gg = qdg[gi + 1], gb = qdg[gi];
        int wr = q_unorm_byte(0.7f * 0.25f + qorc[0]);
        int wg = q_unorm_byte(0.2f * 0.25f + qorc[1]);
        int wb = q_unorm_byte(0.4f * 0.25f + qorc[2]);
        printf("[hdcheck] Q4 ambient gpu=(%d,%d,%d) cpu=(%d,%d,%d)\n", gr, gg, gb, wr, wg, wb);
        CHECK(abs(gr - wr) <= 1 && abs(gg - wg) <= 1 && abs(gb - wb) <= 1, "Q4 ambient composition within +-1");
    }

    // Q5. SATURATION + bounds/finiteness witnesses. The pre-clamp PBR output is
    //     unbounded near the mirror delta (D ~ 1/(pi*r^4) as r -> 0 at facing
    //     geometry) - the UNORM8 store clamps to [0,1], which is the documented
    //     bound; every kernel division is guarded positive (facing guard,
    //     den > 0, G denominators > 0), so no NaN/inf path exists. Witnesses:
    //     the D-peak configuration outputs ~1.27 -> EXACTLY 255 (super-unit
    //     clamp), and the frame carries content (non-vacuous). ------------------
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 1.0f, 0.5f) == 0, "Q5 set rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qml, 0.0f, 1) == 0, "Q5 draw rc");
    CHECK(nh_composite() == 0, "Q5 composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q5 copy");
    {
        float qorc[3];
        float pxw5 = (2.0f * 32.5f / 64.0f - 1.0f) * 7.0f / qf;
        float pyw5 = (1.0f - 2.0f * 32.5f / 64.0f) * 7.0f / qf;
        pbr_oracle(1.0f, 1.0f, 1.0f, 0, 0, 1, -pxw5, -pyw5, 7.0f,
                   qml[0], qml[1], qml[2], qml[0], qml[1], qml[2], 1.0f, 0.5f, qorc);
        int gi = (32 * 64 + 32) * 4;
        printf("[hdcheck] Q5 saturation oracle=(%.6f,%.6f,%.6f) gpu=(%d,%d,%d)\n",
               (double)qorc[0], (double)qorc[1], (double)qorc[2],
               (int)qdg[gi + 2], (int)qdg[gi + 1], (int)qdg[gi]);
        // Light (0,0,1) bundles light_color (0,0,1): ONLY the B channel carries
        // content (R/G multiply by lc.r/lc.g = 0); the B channel's pre-clamp
        // output is super-unit (~1.27 at the D peak) -> UNORM clamps to 255.
        CHECK(qorc[2] > 1.0f, "Q5 oracle B output super-unit (pre-clamp)");
        CHECK(q_unorm_byte(qorc[2]) == 255, "Q5 oracle clamps B to 255");
        CHECK(qdg[gi] == 255 && qdg[gi + 1] == 0 && qdg[gi + 2] == 0,
              "Q5 UNORM saturation EXACTLY 255 (B; R/G zero under light (0,0,1))");
        int qcontent = 0;
        for (int k = 0; k < W * H * 4; k += 4) {
            if (qdg[k] != 6 || qdg[k + 1] != 3 || qdg[k + 2] != 3) qcontent++;
        }
        CHECK(qcontent > 0, "Q5 frame carries content (non-vacuous)");
    }

    // Q6. SETTER refusals + behavioral no-mutation proofs. ----------------------
    // Capture the good frame first (the post-refusal redraw target).
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "Q6 good set rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q6 good draw rc");
    CHECK(nh_composite() == 0, "Q6 good composite");
    static uint8_t qgood[W * H * 4];
    CHECK(nh_copy_pixels(qgood, (size_t)(W * H * 4)) == 0, "Q6 good copy");
    CHECK(nh3d_set_material_3d(NAN, 0.0f, 0.0f, 0.5f, 0.5f) == 1, "Q6 NaN albedo refused");
    CHECK(nh3d_set_material_3d(0.0f, INFINITY, 0.0f, 0.5f, 0.5f) == 1, "Q6 inf albedo refused");
    CHECK(nh3d_set_material_3d(0.0f, 0.0f, NAN, 0.5f, 0.5f) == 1, "Q6 NaN albedo b refused");
    CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, NAN, 0.5f) == 1, "Q6 NaN metallic refused");
    CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.5f, INFINITY) == 1, "Q6 inf roughness refused");
    CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.5f, -INFINITY) == 1, "Q6 -inf roughness refused");
    CHECK(nh3d_set_material_pbr_3d(2) == 1, "Q6 enabled=2 refused");
    CHECK(nh3d_set_material_pbr_3d(-1) == 1, "Q6 enabled=-1 refused");
    CHECK(nh3d_set_material(NULL, 0.5f, 0.5f, 0.5f, 0.5f, 0.5f) == 1, "Q6 NULL host core refused");
    CHECK(nh3d_set_material_pbr(NULL, 1) == 1, "Q6 NULL host core refused (pbr)");
    // Out-of-domain FINITE values are accepted (the shader clamps - documented
    // deviation from the refuse-out-of-domain convention).
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 5.0f, -3.0f) == 0, "Q6 out-of-domain finite accepted");
    // Behavioral no-mutation: restore the good state explicitly and redraw -
    // the frame must be BYTE-IDENTICAL to the pre-refusal capture (a refusal
    // mutated nothing, and the knob stayed ON through the refusals).
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "Q6 restore set rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q6 redraw rc");
    CHECK(nh_composite() == 0, "Q6 redraw composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q6 redraw copy");
    {
        int qd6 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qgood[k] != qdg[k]) qd6++; }
        printf("[hdcheck] Q6 refusal no-mutation framediff=%d\n", qd6);
        CHECK(qd6 == 0, "Q6 refusals left the render byte-identical (no mutation)");
    }

    // Q7. RESIZE rebuild with the PBR bind group live (the round-104 stale-
    //     handle trap family): the PBR variant's bind group CAPTURES the shadow
    //     view, so it joins the resolution-resize rebuild list. A resize while
    //     PBR is ON must keep drawing, and the frame stays identical (the map
    //     is all-lit at every resolution - the resize's invalidation clear). ---
    CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "Q7 resize 256 rc (PBR bg live)");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q7 draw@256 rc");
    CHECK(nh_composite() == 0, "Q7 composite@256");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q7 copy@256");
    {
        int qd7 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qgood[k] != qdg[k]) qd7++; }
        printf("[hdcheck] Q7 resize-256 framediff=%d\n", qd7);
        CHECK(qd7 == 0, "Q7 post-resize PBR frame identical (rebuilt bg samples the new all-lit view)");
    }
    CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "Q7 restore 512 rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q7 draw@512 rc");
    CHECK(nh_composite() == 0, "Q7 composite@512");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q7 copy@512");
    {
        int qd7b = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qgood[k] != qdg[k]) qd7b++; }
        CHECK(qd7b == 0, "Q7 restore-512 PBR frame identical");
    }

    // Q8. ROTATED-MODEL view-direction witness: vp = P*V*rot_y(30deg) with an
    //     OFF-AXIS eye (3,2,5) - the C-side null-space extraction must return
    //     R^-1*E (model-aware), NOT E. The quad stays axis-aligned in object
    //     space (normals +Z_obj); the oracle reconstructs the probe pixel's
    //     object-space position by ray-plane intersection in OBJECT space:
    //     P_obj = R^-1*(E + t*d) with the z-component constraint P_obj.z = 0
    //     solving for t (one linear solve). Plus the cam-sensitivity
    //     non-vacuity witness: a heavily perturbed camera oracle MUST diverge
    //     measurably where the GPU matches the known-eye oracle (the V-
    //     reconstruction path has teeth against extraction bugs). -------------
    {
        float qR[16], qRi[16], qV2[16], qtmp[16], qvp2[16];
        q_rot_y(qR, 0.5235988f);                      // 30 degrees
        q_rot_y(qRi, -0.5235988f);                    // inverse
        q_look_at(qV2, 3.0f, 2.0f, 5.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(qtmp, qP, qV2);
        q_m4mul(qvp2, qtmp, qR);                      // vp = P*V*R
        // Probe pixel: the projection of the object-space quad center (origin).
        float cw = qvp2[15];
        CHECK(cw > 0.0f, "Q8 origin w positive");
        float cnx = qvp2[12] / cw, cny = qvp2[13] / cw;
        int qpx8 = (int)((cnx * 0.5f + 0.5f) * 64.0f);
        int qpy8 = (int)((0.5f - cny * 0.5f) * 64.0f);
        // Quad projected-extent sanity: the probe pixel must sit inside the
        // quad's screen bounding box (the witness is on the quad, not background).
        float lo_x = 1e9f, hi_x = -1e9f, lo_y = 1e9f, hi_y = -1e9f;
        float corners[4][3] = { {-1.5f, -1.5f, 0.0f}, {1.5f, -1.5f, 0.0f}, {1.5f, 1.5f, 0.0f}, {-1.5f, 1.5f, 0.0f} };
        for (int k = 0; k < 4; k++) {
            // The vertex stream carries OBJECT-space positions and vp2 ALREADY
            // includes R (vp = P*V*R) - project the object-space corner through
            // vp2 DIRECTLY (pre-multiplying by R here would apply it twice).
            float cx2 = qvp2[0] * corners[k][0] + qvp2[4] * corners[k][1] + qvp2[8] * corners[k][2] + qvp2[12];
            float cy2 = qvp2[1] * corners[k][0] + qvp2[5] * corners[k][1] + qvp2[9] * corners[k][2] + qvp2[13];
            float cw2 = qvp2[3] * corners[k][0] + qvp2[7] * corners[k][1] + qvp2[11] * corners[k][2] + qvp2[15];
            CHECK(cw2 > 0.0f, "Q8 corner w positive");
            float nx2 = cx2 / cw2, ny2 = cy2 / cw2;
            float pxf = (nx2 * 0.5f + 0.5f) * 64.0f;
            float pyf = (0.5f - ny2 * 0.5f) * 64.0f;
            if (pxf < lo_x) lo_x = pxf;
            if (pxf > hi_x) hi_x = pxf;
            if (pyf < lo_y) lo_y = pyf;
            if (pyf > hi_y) hi_y = pyf;
        }
        CHECK((float)qpx8 >= lo_x - 1.0f && (float)qpx8 <= hi_x + 1.0f &&
              (float)qpy8 >= lo_y - 1.0f && (float)qpy8 <= hi_y + 1.0f, "Q8 probe pixel inside quad bbox");
        // Object-space ray-plane solve for the probe pixel's position.
        float ndx = 2.0f * ((float)qpx8 + 0.5f) / 64.0f - 1.0f;
        float ndy = 1.0f - 2.0f * ((float)qpy8 + 0.5f) / 64.0f;
        float dvx = ndx / qf, dvy = ndy / qf, dvz = -1.0f;   // view-space ray dir
        // World direction = V2^-1 rotation * dv (columns of V2^-1 = rows of V2:
        // s2, u2, -f2 - recomputed from the eye/target/up).
        float fx2 = -3.0f, fy2 = -2.0f, fz2 = -5.0f;
        float fl2 = sqrtf(fx2 * fx2 + fy2 * fy2 + fz2 * fz2);
        fx2 /= fl2; fy2 /= fl2; fz2 /= fl2;
        float sx2 = fy2 * 0.0f - fz2 * 1.0f, sy2 = fz2 * 0.0f - fx2 * 0.0f, sz2 = fx2 * 1.0f - fy2 * 0.0f;
        float sl2 = sqrtf(sx2 * sx2 + sy2 * sy2 + sz2 * sz2);
        sx2 /= sl2; sy2 /= sl2; sz2 /= sl2;
        float ux2 = sy2 * fz2 - sz2 * fy2, uy2 = sz2 * fx2 - sx2 * fz2, uz2 = sx2 * fy2 - sy2 * fx2;
        float dwx = dvx * sx2 + dvy * ux2 + dvz * (-fx2);
        float dwy = dvx * sy2 + dvy * uy2 + dvz * (-fy2);
        float dwz = dvx * sz2 + dvy * uz2 + dvz * (-fz2);
        // R^-1*E and R^-1*d (column-major apply).
        float riE[3], rid[3];
        riE[0] = qRi[0] * 3.0f + qRi[4] * 2.0f + qRi[8] * 5.0f;
        riE[1] = qRi[1] * 3.0f + qRi[5] * 2.0f + qRi[9] * 5.0f;
        riE[2] = qRi[2] * 3.0f + qRi[6] * 2.0f + qRi[10] * 5.0f;
        rid[0] = qRi[0] * dwx + qRi[4] * dwy + qRi[8] * dwz;
        rid[1] = qRi[1] * dwx + qRi[5] * dwy + qRi[9] * dwz;
        rid[2] = qRi[2] * dwx + qRi[6] * dwy + qRi[10] * dwz;
        CHECK(fabsf(rid[2]) > 1e-6f, "Q8 ray not parallel to the quad plane");
        float t8 = -riE[2] / rid[2];
        CHECK(t8 > 0.0f, "Q8 hit in front of the camera");
        float pobj[3], vobj[3];
        pobj[0] = riE[0] + t8 * rid[0];
        pobj[1] = riE[1] + t8 * rid[1];
        pobj[2] = riE[2] + t8 * rid[2];
        vobj[0] = riE[0] - pobj[0];
        vobj[1] = riE[1] - pobj[1];
        vobj[2] = riE[2] - pobj[2];
        float qorc8[3];
        pbr_oracle(0.7f, 0.2f, 0.4f, 0, 0, 1, vobj[0], vobj[1], vobj[2],
                   qL2[0], qL2[1], qL2[2], qL2[0], qL2[1], qL2[2], 0.5f, 0.5f, qorc8);
        CHECK(vobj[2] > 0.0f, "Q8 facing (N.V > 0 - witness not vacuous)");
        CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "Q8 set rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp2, qL2, 0.0f, 1) == 0, "Q8 draw rc");
        CHECK(nh_composite() == 0, "Q8 composite");
        CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q8 copy");
        int gi8 = (qpy8 * 64 + qpx8) * 4;
        int gr8 = qdg[gi8 + 2], gg8 = qdg[gi8 + 1], gb8 = qdg[gi8];
        int wr8 = q_unorm_byte(qorc8[0]), wg8 = q_unorm_byte(qorc8[1]), wb8 = q_unorm_byte(qorc8[2]);
        printf("[hdcheck] Q8 rotated-model gpu=(%d,%d,%d) cpu=(%d,%d,%d) probe=(%d,%d) cam_obj=(%.4f,%.4f,%.4f)\n",
               gr8, gg8, gb8, wr8, wg8, wb8, qpx8, qpy8, (double)riE[0], (double)riE[1], (double)riE[2]);
        CHECK(abs(gr8 - wr8) <= 1 && abs(gg8 - wg8) <= 1 && abs(gb8 - wb8) <= 1,
              "Q8 rotated-model parity (model-aware camera extraction)");
        // Cam-sensitivity non-vacuity: the perturbed-camera oracle (cam +
        // (5,3,0) - a ~40-degree V rotation) MUST diverge from the known-eye
        // oracle measurably at a sharp point, where the GPU matches the
        // known-eye oracle. Sharp point: m=1, r=0.1 under the frontal light
        // (the D denominator is smallest there). Scan the quad's pixel region,
        // preferring a pixel whose KNOWN-eye byte is INFORMATIVE (strictly
        // between 0 and 255 on every channel - a saturated match would be a
        // weak witness); the overall max divergence is reported regardless.
        float qorcK[3], qorcP[3];
        int best_dx = -1, best_dy = -1, best_div = 0;
        int bi_dx = -1, bi_dy = -1, bi_div = 0;
        for (int yy = 20; yy <= 44; yy++) {
            for (int xx = 20; xx <= 44; xx++) {
                float ndx2 = 2.0f * ((float)xx + 0.5f) / 64.0f - 1.0f;
                float ndy2 = 1.0f - 2.0f * ((float)yy + 0.5f) / 64.0f;
                float px2 = ndx2 * 7.0f / qf, py2 = ndy2 * 7.0f / qf;
                pbr_oracle(0.7f, 0.2f, 0.4f, 0, 0, 1, -px2, -py2, 7.0f,
                           qL1[0], qL1[1], qL1[2], qL1[0], qL1[1], qL1[2], 1.0f, 0.1f, qorcK);
                pbr_oracle(0.7f, 0.2f, 0.4f, 0, 0, 1, -(px2 - 5.0f), -(py2 - 3.0f), 7.0f,
                           qL1[0], qL1[1], qL1[2], qL1[0], qL1[1], qL1[2], 1.0f, 0.1f, qorcP);
                int bk0 = q_unorm_byte(qorcK[0]), bk1 = q_unorm_byte(qorcK[1]), bk2 = q_unorm_byte(qorcK[2]);
                int dvv = abs(bk0 - q_unorm_byte(qorcP[0]))
                        + abs(bk1 - q_unorm_byte(qorcP[1]))
                        + abs(bk2 - q_unorm_byte(qorcP[2]));
                if (dvv > best_div) { best_div = dvv; best_dx = xx; best_dy = yy; }
                int info = (bk0 > 0 && bk0 < 255 && bk1 > 0 && bk1 < 255 && bk2 > 0 && bk2 < 255);
                if (info && dvv > bi_div) { bi_div = dvv; bi_dx = xx; bi_dy = yy; }
            }
        }
        printf("[hdcheck] Q8 cam-sensitivity max oracle divergence=%d at (%d,%d); informative-known best=%d at (%d,%d)\n",
               best_div, best_dx, best_dy, bi_div, bi_dx, bi_dy);
        CHECK(best_div >= 2, "Q8 perturbed-cam oracle diverges (V-path witness has teeth)");
        CHECK(bi_div >= 2, "Q8 informative-known divergence pixel exists (non-vacuous match target)");
        // Draw the sharp point and verify the GPU matches the KNOWN-eye oracle
        // at the informative divergence pixel (not the perturbed one).
        CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 1.0f, 0.1f) == 0, "Q8b set rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL1, 0.0f, 1) == 0, "Q8b draw rc");
        CHECK(nh_composite() == 0, "Q8b composite");
        CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q8b copy");
        {
            float ndx3 = 2.0f * ((float)bi_dx + 0.5f) / 64.0f - 1.0f;
            float ndy3 = 1.0f - 2.0f * ((float)bi_dy + 0.5f) / 64.0f;
            float px3 = ndx3 * 7.0f / qf, py3 = ndy3 * 7.0f / qf;
            pbr_oracle(0.7f, 0.2f, 0.4f, 0, 0, 1, -px3, -py3, 7.0f,
                       qL1[0], qL1[1], qL1[2], qL1[0], qL1[1], qL1[2], 1.0f, 0.1f, qorcK);
            int giK = (bi_dy * 64 + bi_dx) * 4;
            int grK = qdg[giK + 2], ggK = qdg[giK + 1], gbK = qdg[giK];
            int wrK = q_unorm_byte(qorcK[0]), wgK = q_unorm_byte(qorcK[1]), wbK = q_unorm_byte(qorcK[2]);
            printf("[hdcheck] Q8b sharp-point gpu=(%d,%d,%d) known-eye=(%d,%d,%d) at (%d,%d)\n",
                   grK, ggK, gbK, wrK, wgK, wbK, bi_dx, bi_dy);
            CHECK(abs(grK - wrK) <= 1 && abs(ggK - wgK) <= 1 && abs(gbK - wbK) <= 1,
                  "Q8b GPU matches known-eye oracle at the divergence pixel");
        }
    }

    // Q9. NEUTRALITY + restore. Knob OFF redraws BYTE-IDENTICAL to the Q0
    //     baseline (the standing-baseline convention), and the PBR frame
    //     DIFFERS from it (additive, not inert). --------------------------------
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "Q9 disable PBR rc");
    // Round-134 CONTRACT REFINEMENT (honest pin-flip accounting, the R126
    // precedent): the DEFAULT lane now CONSUMES the material state (the arc's
    // feature - imported glTF factors reach the GPU render), so the knob-off
    // neutrality redraw requires the material state at its DEFAULTS. The
    // pre-round-134 witness left the Q-section's dirty parity state in place
    // (then invisible: only the PBR variant consumed it - the dirty-state
    // redraw measures framediff 1728; the defaults measure 0). The witness's
    // INTENT (knob-off path == Q0 baseline) is preserved under the refined
    // contract: consumers that never call the setters (default state) stay
    // byte-identical - the measured old-vs-new probe result + every standing
    // section below.
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "Q9 restore material defaults rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "Q9 restore emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "Q9 restore unlit off rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q9 neutrality draw rc");
    CHECK(nh_composite() == 0, "Q9 neutrality composite");
    static uint8_t qneu[W * H * 4];
    CHECK(nh_copy_pixels(qneu, (size_t)(W * H * 4)) == 0, "Q9 neutrality copy");
    {
        int qd9 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qbase[k] != qneu[k]) qd9++; }
        printf("[hdcheck] Q9 neutrality framediff=%d\n", qd9);
        CHECK(qd9 == 0, "Q9 knob-off redraw BYTE-IDENTICAL to baseline");
    }
    // Non-inert: a PBR frame at the same vp/light/ambient differs from the
    // Lambert baseline (different albedo source + shading model).
    CHECK(nh3d_set_material_pbr_3d(1) == 0, "Q9 re-enable PBR rc");
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "Q9 set rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "Q9 pbr draw rc");
    CHECK(nh_composite() == 0, "Q9 pbr composite");
    CHECK(nh_copy_pixels(qdg, (size_t)(W * H * 4)) == 0, "Q9 pbr copy");
    {
        int qd9b = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qbase[k] != qdg[k]) qd9b++; }
        printf("[hdcheck] Q9 pbr-vs-lambert framediff=%d\n", qd9b);
        CHECK(qd9b > 0, "Q9 PBR frame differs from Lambert baseline (additive, not inert)");
    }
    // Restore hygiene: knob OFF + default material state.
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "Q9 restore knob rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "Q9 restore material rc");

    // R. Round 108: MULTI-LIGHT SHADOW SLOTS. Runs LAST (R101-R107 neutrality
    // convention): every assert above stays byte-identical. The shadow channel
    // generalizes from its singleton state model to NH3D_MAX_SHADOW_LIGHTS = 2
    // PER-LIGHT SLOTS: slot 0 IS the former singleton (every un-indexed entry
    // operates on it - the standing baselines above prove neutrality), slot 1
    // carries an independent direction / volume / eye / bias and its own shadow
    // texture + view (lazy, isolated). The RESOLUTION stays shared. Five parts:
    //   R0 TWO-LIGHT SCENE: a dedicated scene (receiver quad (0,0,-6) hs 2.5
    //      blue, occluders (0.75,0,-3) and (2.25,0,-3) hs 0.5 red) rendered
    //      into BOTH slots' maps - slot 0 under the DEFAULT light, slot 1 under
    //      the K-section rational tilt L1 = normalize(1,0,1). Per-slot closed-
    //      form oracles (the R100/R101 technique, light-parameterized via
    //      sh_expected_depth_v / sh_texel_lv): each occluder's texel matches
    //      its OWN light's expected depth; each shadow center shares its
    //      occluder's texel (STRUCTURAL IDENTITY x4 - the exact rational
    //      displacement design: L0 displaces by dz*(0.25,0.25), L1 by dz*(1,0));
    //      shadow-center depths below the receiver's own depths; the two maps
    //      differ element-wise (independent lights record different geometry);
    //      per-slot cleared-background texels read exactly 1.0.
    //   R1 PER-SLOT SETTER INDEPENDENCE: changing slot 1's light AND volume
    //      leaves slot 0's map BYTE-IDENTICAL (element-wise full compare) while
    //      slot 1's map clears to all-lit (per-slot invalidation policy); the
    //      bias setters (per slot) clear NOTHING (consumption, not contents).
    //   R2 INVALID-SLOT REFUSALS: slot >= cap and negative slots across ALL
    //      nine indexed entries -> rc 1 (rc 0 for the readback COUNT form) with
    //      element-wise no-mutation proofs of BOTH maps and the scene target.
    //   R3 RESIZE REBUILD EXTENSION (the Q7-style resize-while-live witness,
    //      per slot, ALL LANES LIVE): slot 1's draw-path bind groups (binary /
    //      PCF / PBR variants) and viz bind groups are made live FIRST, then
    //      set_resolution(256) recreates BOTH textures and rebuilds every
    //      capturing bind group (the ten-site list) with the new views passed
    //      explicitly; both maps read back at 256^2 all-lit; both re-render and
    //      draw correctly at 256 (per-slot oracle ordering + per-slot draw
    //      witnesses through the REBUILT groups); restore 512 + re-render is
    //      BYTE-IDENTICAL to the pre-resize snapshots (round-trip fidelity per
    //      slot).
    //   R4 CONSUMPTION MODEL (per-draw light index): the SAME scene drawn twice
    //      differing ONLY in light_slot - three receiver pixels each provably
    //      modulated by their OWN slot's map: (0,-0.75,-6) black under slot 0 /
    //      blue under slot 1; (-2.25,0,-6) and (-0.75,0,-6) blue under slot 0 /
    //      black under slot 1 (the exact rational-displacement predictions).
    //   R5 restore hygiene (slot 0 light + bias back to defaults).
    // The dual-slot lifecycle (two textures, shared pipeline, per-slot bind
    // groups, dual staging, resize rebuild of both) was PRE-VERIFIED on real
    // Metal via a standalone probe BEFORE wiring (abort-trap discipline; the
    // probe caught three data-misuse bugs - an index-buffer overflow from a
    // conflated vertex/index base parameter, a missing matrix z-term in a probe
    // transform, and undersized buffer ranges that aborted validation - see the
    // header record). CAP-BIT DECISION: NO new capability bit (slot 1 adds no
    // resource/usage/pipeline SHAPE; bit3 keeps its round-100 meaning).
    // R0 -------------------------------------------------------------------------
    static float rverts[3 * 4 * 8];
    static uint16_t ridx[3 * 6];
    add_quad_at(rverts, ridx, 0, 0, 0.0f, 0.0f, -6.0f, 2.5f, 1);            // mesh 0: receiver, blue
    add_quad_at(rverts + 32, ridx + 6, 0, 0, 0.75f, 0.0f, -3.0f, 0.5f, 0);  // mesh 1: occluder A, red
    add_quad_at(rverts + 64, ridx + 12, 0, 0, 2.25f, 0.0f, -3.0f, 0.5f, 0); // mesh 2: occluder B, red
    const uint64_t rvoff[3] = { 0, 4, 8 }, rvn[3] = { 4, 4, 4 };
    const uint64_t rioff[3] = { 0, 6, 12 }, rin[3] = { 6, 6, 6 };
    const float rL0[3] = { 0.25f, 0.25f, 1.0f };   // slot 0 light (the default convention)
    const float rL1[3] = { 1.0f, 0.0f, 1.0f };     // slot 1 light (K-section rational tilt)
    // Slot 1's light configured PRE-resource (state-only; the creation-time
    // clear covers invalidation - the pre-creation semantics of the setters).
    CHECK(nh3d_shadow_set_light_at_3d(rL1, 1) == 0, "R0 set slot 1 light rc");
    CHECK(nh3d_shadow_render_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1) == 0, "R0 slot 0 render rc");
    CHECK(nh3d_shadow_render_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1, 1) == 0, "R0 slot 1 render rc (lazy creation)");
    static float rs0[512 * 512], rs1[512 * 512];
    CHECK(nh3d_shadow_readback_at_3d(rs0, 512 * 512, 0) == 512 * 512, "R0 slot 0 readback count");
    CHECK(nh3d_shadow_readback_at_3d(rs1, 512 * 512, 1) == 512 * 512, "R0 slot 1 readback count");
    // Per-slot closed-form oracles: occluder depths + structural identity + ordering.
    {
        const float rLn0[3] = { 0.25f / sqrtf(1.125f), 0.25f / sqrtf(1.125f), 1.0f / sqrtf(1.125f) };
        const float rLn1[3] = { 1.0f / sqrtf(2.0f), 0.0f, 1.0f / sqrtf(2.0f) };
        // Occluder A center (0.75,0,-3): L0 -> ~0.582864, L1 -> ~0.549718.
        // Occluder B center (2.25,0,-3): L0 -> ~0.571816, L1 -> ~0.516573.
        int ta0 = sh_texel_lv(rLn0, 512, 0.75f, 0.0f, -3.0f);
        int tb0 = sh_texel_lv(rLn0, 512, 2.25f, 0.0f, -3.0f);
        int ta1 = sh_texel_lv(rLn1, 512, 0.75f, 0.0f, -3.0f);
        int tb1 = sh_texel_lv(rLn1, 512, 2.25f, 0.0f, -3.0f);
        float ea0 = sh_expected_depth_v(rLn0, 0.75f, 0.0f, -3.0f, 8.0f, 40.0f);
        float eb0 = sh_expected_depth_v(rLn0, 2.25f, 0.0f, -3.0f, 8.0f, 40.0f);
        float ea1 = sh_expected_depth_v(rLn1, 0.75f, 0.0f, -3.0f, 8.0f, 40.0f);
        float eb1 = sh_expected_depth_v(rLn1, 2.25f, 0.0f, -3.0f, 8.0f, 40.0f);
        printf("[hdcheck] R0 slot0 occA=%.6f want=%.6f occB=%.6f want=%.6f | slot1 occA=%.6f want=%.6f occB=%.6f want=%.6f\n",
               (double)rs0[ta0], (double)ea0, (double)rs0[tb0], (double)eb0,
               (double)rs1[ta1], (double)ea1, (double)rs1[tb1], (double)eb1);
        CHECK(fabsf(rs0[ta0] - ea0) <= 0.002f, "R0 slot 0 occluder A depth matches L0 oracle");
        CHECK(fabsf(rs0[tb0] - eb0) <= 0.002f, "R0 slot 0 occluder B depth matches L0 oracle");
        CHECK(fabsf(rs1[ta1] - ea1) <= 0.002f, "R0 slot 1 occluder A depth matches L1 oracle");
        CHECK(fabsf(rs1[tb1] - eb1) <= 0.002f, "R0 slot 1 occluder B depth matches L1 oracle");
        // Structural identity x4: each shadow center shares its occluder's light
        // ray -> the same texel (exact rational displacement: L0 dz*(0.25,0.25),
        // L1 dz*(1,0), dz = -3 from occluder z=-3 to receiver z=-6).
        int sa0 = sh_texel_lv(rLn0, 512, 0.0f, -0.75f, -6.0f);    // occA's L0 shadow center
        int sb0 = sh_texel_lv(rLn0, 512, 1.5f, -0.75f, -6.0f);    // occB's L0 shadow center
        int sa1 = sh_texel_lv(rLn1, 512, -2.25f, 0.0f, -6.0f);    // occA's L1 shadow center
        int sb1 = sh_texel_lv(rLn1, 512, -0.75f, 0.0f, -6.0f);    // occB's L1 shadow center
        CHECK(sa0 == ta0, "R0 slot 0 occA shadow-center texel == occluder texel (structural identity)");
        CHECK(sb0 == tb0, "R0 slot 0 occB shadow-center texel == occluder texel (structural identity)");
        CHECK(sa1 == ta1, "R0 slot 1 occA shadow-center texel == occluder texel (structural identity)");
        CHECK(sb1 == tb1, "R0 slot 1 occB shadow-center texel == occluder texel (structural identity)");
        // Ordering: the recorded occluder depth sits strictly below the
        // receiver's own depth at the shadow center (the shadow is real).
        float ra0 = sh_expected_depth_v(rLn0, 0.0f, -0.75f, -6.0f, 8.0f, 40.0f);
        float rb0 = sh_expected_depth_v(rLn0, 1.5f, -0.75f, -6.0f, 8.0f, 40.0f);
        float ra1 = sh_expected_depth_v(rLn1, -2.25f, 0.0f, -6.0f, 8.0f, 40.0f);
        float rb1 = sh_expected_depth_v(rLn1, -0.75f, 0.0f, -6.0f, 8.0f, 40.0f);
        CHECK(rs0[sa0] < ra0, "R0 slot 0 occA shadow-center depth below receiver depth");
        CHECK(rs0[sb0] < rb0, "R0 slot 0 occB shadow-center depth below receiver depth");
        CHECK(rs1[sa1] < ra1, "R0 slot 1 occA shadow-center depth below receiver depth");
        CHECK(rs1[sb1] < rb1, "R0 slot 1 occB shadow-center depth below receiver depth");
        // The two maps genuinely differ (independent lights record different geometry).
        int rdiff = 0;
        for (int k = 0; k < 512 * 512; k++) { if (rs0[k] != rs1[k]) rdiff++; }
        printf("[hdcheck] R0 maps differ in %d/262144 texels\n", rdiff);
        CHECK(rdiff > 0, "R0 the two slot maps are genuinely different (independent lights)");
        // Per-slot cleared-background texels (inside the volume, outside every
        // silhouette under BOTH lights): exactly 1.0.
        int bg0 = sh_texel_lv(rLn0, 512, 0.0f, 6.0f, -6.0f);
        int bg1 = sh_texel_lv(rLn1, 512, 0.0f, 6.0f, -6.0f);
        CHECK(rs0[bg0] == 1.0f, "R0 slot 0 background cleared 1.0");
        CHECK(rs1[bg1] == 1.0f, "R0 slot 1 background cleared 1.0");
    }
    // R1 -------------------------------------------------------------------------
    // Snapshot slot 0's map, then change slot 1's light AND volume: slot 0 must
    // stay BYTE-IDENTICAL while slot 1's map clears to all-lit (per-slot
    // invalidation). The bias setters (per slot) must clear NOTHING.
    static float rs0b[512 * 512], rs1b[512 * 512];
    CHECK(nh3d_shadow_readback_at_3d(rs0b, 512 * 512, 0) == 512 * 512, "R1 slot 0 snapshot count");
    const float rL1b[3] = { 0.0f, 1.0f, 1.0f };   // a DIFFERENT slot-1 direction
    CHECK(nh3d_shadow_set_light_at_3d(rL1b, 1) == 0, "R1 change slot 1 light rc");
    CHECK(nh3d_shadow_set_volume_at_3d(6.0f, 8.0f, 40.0f, 1) == 0, "R1 change slot 1 volume rc");
    CHECK(nh3d_shadow_readback_at_3d(rs0b, 512 * 512, 0) == 512 * 512, "R1 slot 0 post-change count");
    {
        int rd0 = 0;
        for (int k = 0; k < 512 * 512; k++) { if (rs0[k] != rs0b[k]) rd0++; }
        printf("[hdcheck] R1 slot 0 diff across slot 1 changes=%d\n", rd0);
        CHECK(rd0 == 0, "R1 slot 0 map BYTE-IDENTICAL across slot 1 light+volume changes (per-slot independence)");
    }
    CHECK(nh3d_shadow_readback_at_3d(rs1b, 512 * 512, 1) == 512 * 512, "R1 slot 1 post-change count");
    {
        int rnon = 0;
        for (int k = 0; k < 512 * 512; k++) { if (rs1b[k] != 1.0f) rnon++; }
        CHECK(rnon == 0, "R1 slot 1 change cleared ITS map all-lit (per-slot invalidation policy)");
        int rtex = 0;
        for (int k = 0; k < 512 * 512; k++) { if (rs0b[k] < 1.0f) rtex++; }
        CHECK(rtex > 0, "R1 slot 0 map retained its recorded content (not cleared by slot 1 changes)");
    }
    // Bias setters: consumption, not contents - NO clear on either map.
    CHECK(nh3d_shadow_set_bias_at_3d(0.05f, 0) == 0, "R1 set slot 0 bias rc");
    CHECK(nh3d_shadow_set_bias_at_3d(0.05f, 1) == 0, "R1 set slot 1 bias rc");
    CHECK(nh3d_shadow_readback_at_3d(rs1b, 512 * 512, 1) == 512 * 512, "R1 slot 1 post-bias count");
    {
        int rdb = 0;
        for (int k = 0; k < 512 * 512; k++) { if (rs0b[k] != rs0[k]) rdb++; }
        CHECK(rdb == 0, "R1 bias setters left slot 0 map byte-identical (no invalidation)");
        int rdb1 = 0;
        for (int k = 0; k < 512 * 512; k++) { if (rs1b[k] != 1.0f) rdb1++; }
        CHECK(rdb1 == 0, "R1 bias setters left slot 1 map all-lit (no invalidation)");
    }
    CHECK(nh3d_shadow_set_bias_at_3d(0.002f, 0) == 0, "R1 restore slot 0 bias rc");
    CHECK(nh3d_shadow_set_bias_at_3d(0.002f, 1) == 0, "R1 restore slot 1 bias rc");
    // Restore slot 1's light + volume to the R0 configuration (each set clears
    // slot 1's map - R3 re-renders anyway).
    CHECK(nh3d_shadow_set_light_at_3d(rL1, 1) == 0, "R1 restore slot 1 light rc");
    CHECK(nh3d_shadow_set_volume_at_3d(8.0f, 8.0f, 40.0f, 1) == 0, "R1 restore slot 1 volume rc");
    // R2 -------------------------------------------------------------------------
    // Invalid-slot refusals across ALL NINE indexed entries (slot >= cap and
    // negative), with element-wise no-mutation proofs of BOTH maps and the
    // scene target (the refusals do no GPU work - not even a viz clear).
    CHECK(nh_composite() == 0, "R2 pre-snapshot composite rc");
    static uint8_t rsa[W * H * 4], rsb[W * H * 4];
    CHECK(nh_copy_pixels(rsa, (size_t)n) == 0, "R2 pre-snapshot copy");
    static float rs20[512 * 512], rs21[512 * 512];
    CHECK(nh3d_shadow_readback_at_3d(rs20, 512 * 512, 0) == 512 * 512, "R2 slot 0 snapshot count");
    CHECK(nh3d_shadow_readback_at_3d(rs21, 512 * 512, 1) == 512 * 512, "R2 slot 1 snapshot count");
    CHECK(nh3d_shadow_set_light_at_3d(rL1, 2) == 1, "R2 slot 2 light refused");
    CHECK(nh3d_shadow_set_light_at_3d(rL1, -1) == 1, "R2 slot -1 light refused");
    CHECK(nh3d_shadow_set_volume_at_3d(8.0f, 8.0f, 40.0f, 2) == 1, "R2 slot 2 volume refused");
    CHECK(nh3d_shadow_set_volume_at_3d(8.0f, 8.0f, 40.0f, -1) == 1, "R2 slot -1 volume refused");
    CHECK(nh3d_shadow_set_bias_at_3d(0.002f, 2) == 1, "R2 slot 2 bias refused");
    CHECK(nh3d_shadow_set_eye_dist_at_3d(24.0f, -1) == 1, "R2 slot -1 eye refused");
    CHECK(nh3d_shadow_render_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1, 2) == 1, "R2 slot 2 render refused");
    {
        float rtmp[16];
        CHECK(nh3d_shadow_readback_at_3d(rtmp, 16, 3) == 0, "R2 slot 3 readback refused (COUNT form 0)");
        CHECK(nh3d_shadow_readback_at_3d(rtmp, 16, -1) == 0, "R2 slot -1 readback refused (COUNT form 0)");
    }
    {
        float rprobes[3] = { 0.0f, -0.75f, -6.0f };
        CHECK(nh3d_shadow_viz_at_3d(rprobes, 1, vp, 2) == 1, "R2 slot 2 viz refused");
        CHECK(nh3d_shadow_viz_pcf_at_3d(rprobes, 1, vp, 1.0f, 2) == 1, "R2 slot 2 viz_pcf refused");
    }
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, 2) == 1, "R2 slot 2 draw refused");
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, -1) == 1, "R2 slot -1 draw refused");
    // Element-wise no-mutation: both maps + the scene target.
    {
        static float rs20b[512 * 512], rs21b[512 * 512];
        CHECK(nh3d_shadow_readback_at_3d(rs20b, 512 * 512, 0) == 512 * 512, "R2 slot 0 post-refusal count");
        CHECK(nh3d_shadow_readback_at_3d(rs21b, 512 * 512, 1) == 512 * 512, "R2 slot 1 post-refusal count");
        int rd20 = 0, rd21 = 0;
        for (int k = 0; k < 512 * 512; k++) {
            if (rs20[k] != rs20b[k]) rd20++;
            if (rs21[k] != rs21b[k]) rd21++;
        }
        printf("[hdcheck] R2 refusals: slot0 diff=%d slot1 diff=%d\n", rd20, rd21);
        CHECK(rd20 == 0, "R2 refusals left slot 0 map byte-identical (no mutation, no clear)");
        CHECK(rd21 == 0, "R2 refusals left slot 1 map byte-identical (no mutation, no clear)");
    }
    CHECK(nh_composite() == 0, "R2 post-refusal composite rc");
    CHECK(nh_copy_pixels(rsb, (size_t)n) == 0, "R2 post-refusal copy");
    {
        int rds = 0;
        for (size_t k = 0; k < (size_t)W * H * 4; k++) { if (rsa[k] != rsb[k]) rds++; }
        CHECK(rds == 0, "R2 refusals left the scene target byte-identical");
    }
    // R3 -------------------------------------------------------------------------
    // Fresh 512 renders of both maps (the round-trip baseline), then make ALL
    // slot-1 lanes live (binary/PCF/PBR draw bind groups + both viz bind
    // groups), resize with everything live, and witness the rebuild per slot.
    CHECK(nh3d_shadow_render_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1) == 0, "R3 slot 0 fresh render rc");
    CHECK(nh3d_shadow_render_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1, 1) == 0, "R3 slot 1 fresh render rc");
    static float rs0c[512 * 512], rs1c[512 * 512];
    CHECK(nh3d_shadow_readback_at_3d(rs0c, 512 * 512, 0) == 512 * 512, "R3 slot 0 baseline count");
    CHECK(nh3d_shadow_readback_at_3d(rs1c, 512 * 512, 1) == 512 * 512, "R3 slot 1 baseline count");
    // Make slot 1's lanes live (each first use creates its dedicated bind group).
    // Screen positions for the R4/R3 witness pixels (the SAME math the C core's
    // viz entries use for quad placement).
    int sxa, sya, sxb, syb, sxc, syc;
    CHECK(screen_pixel(vp, 0.0f, -0.75f, -6.0f, &sxa, &sya) == 1, "R3 occA L0-shadow pixel on screen");
    CHECK(screen_pixel(vp, -2.25f, 0.0f, -6.0f, &sxb, &syb) == 1, "R3 occA L1-shadow pixel on screen");
    CHECK(screen_pixel(vp, -0.75f, 0.0f, -6.0f, &sxc, &syc) == 1, "R3 occB L1-shadow pixel on screen");
    // Binary variant: slot 1 draw (creates g_3d_bg1); the occA L1-shadow pixel
    // reads black through the freshly created group.
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, 1) == 0, "R3 slot 1 binary draw rc (creates bg1)");
    CHECK(nh_composite() == 0, "R3 binary draw composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R3 binary draw copy rc");
    CHECK(PXC(sxb, syb, 0) == 0 && PXC(sxb, syb, 1) == 0 && PXC(sxb, syb, 2) == 0, "R3 slot 1 binary draw: occA L1-shadow pixel black (new bg1)");
    // PCF variant: knob ON + slot 1 draw (creates g_3d_pcfbg1); deep extreme
    // converges to black.
    CHECK(nh3d_shadow_set_pcf_3d(1, 1.0f) == 0, "R3 pcf on rc");
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, 1) == 0, "R3 slot 1 pcf draw rc (creates pcfbg1)");
    CHECK(nh_composite() == 0, "R3 pcf draw composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R3 pcf draw copy rc");
    CHECK(PXC(sxb, syb, 0) == 0, "R3 slot 1 PCF draw: deep extreme black (new pcfbg1)");
    CHECK(nh3d_shadow_set_pcf_3d(0, 1.0f) == 0, "R3 pcf off rc");
    // PBR variant: knob ON + material + slot 1 draw (creates g_3d_pbgb1); the
    // shadowed pixel is EXACTLY zero (the shadow factor multiplies everything).
    CHECK(nh3d_set_material_pbr_3d(1) == 0, "R3 pbr on rc");
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "R3 material rc");
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 0.25f, 1, 1) == 0, "R3 slot 1 pbr draw rc (creates pbgb1)");
    CHECK(nh_composite() == 0, "R3 pbr draw composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R3 pbr draw copy rc");
    CHECK(PXC(sxb, syb, 0) == 0 && PXC(sxb, syb, 1) == 0 && PXC(sxb, syb, 2) == 0, "R3 slot 1 PBR draw: shadowed pixel exactly zero (new pbgb1)");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "R3 pbr off rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "R3 material restore rc");
    // Viz lanes: slot 1 binary + PCF viz (create g_3d_svbg1 / g_3d_svpbg1); the
    // occA L1-shadow probe reads 0 through each.
    {
        float rprobes[3] = { -2.25f, 0.0f, -6.0f };
        CHECK(nh3d_shadow_viz_at_3d(rprobes, 1, vp, 1) == 0, "R3 slot 1 viz rc (creates svbg1)");
        CHECK(nh_composite() == 0, "R3 viz composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R3 viz copy rc");
        CHECK(PXC(sxb, syb, 2) == 0, "R3 slot 1 viz: shadow probe reads 0 (new svbg1)");
        CHECK(nh3d_shadow_viz_pcf_at_3d(rprobes, 1, vp, 1.0f, 1) == 0, "R3 slot 1 viz_pcf rc (creates svpbg1)");
        CHECK(nh_composite() == 0, "R3 viz_pcf composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R3 viz_pcf copy rc");
        CHECK(PXC(sxb, syb, 2) == 0, "R3 slot 1 viz_pcf: deep extreme reads 0 (new svpbg1)");
    }
    // THE RESIZE with every lane live: both textures recreate, all capturing
    // bind groups rebuild with the new views (the ten-site list), both staging
    // lanes reset, both targets clear all-lit.
    CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "R3 resize 256 rc (all lanes live, both slots)");
    static float rs0d[256 * 256], rs1d[256 * 256];
    CHECK(nh3d_shadow_readback_at_3d(rs0d, 256 * 256, 0) == 256 * 256, "R3 slot 0 post-resize count 256^2 (staging reset)");
    CHECK(nh3d_shadow_readback_at_3d(rs1d, 256 * 256, 1) == 256 * 256, "R3 slot 1 post-resize count 256^2 (staging reset)");
    {
        int rn0 = 0, rn1 = 0;
        for (int k = 0; k < 256 * 256; k++) {
            if (rs0d[k] != 1.0f) rn0++;
            if (rs1d[k] != 1.0f) rn1++;
        }
        CHECK(rn0 == 0, "R3 resize cleared slot 0 map all-lit (invalidation policy)");
        CHECK(rn1 == 0, "R3 resize cleared slot 1 map all-lit (invalidation policy)");
    }
    // Re-render both at 256; per-slot oracle ordering at 256 (the resolution-
    // parameterized light texel oracle).
    CHECK(nh3d_shadow_render_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1) == 0, "R3 slot 0 render@256 rc");
    CHECK(nh3d_shadow_render_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1, 1) == 0, "R3 slot 1 render@256 rc");
    CHECK(nh3d_shadow_readback_at_3d(rs0d, 256 * 256, 0) == 256 * 256, "R3 slot 0 render@256 count");
    CHECK(nh3d_shadow_readback_at_3d(rs1d, 256 * 256, 1) == 256 * 256, "R3 slot 1 render@256 count");
    {
        const float rLn0[3] = { 0.25f / sqrtf(1.125f), 0.25f / sqrtf(1.125f), 1.0f / sqrtf(1.125f) };
        const float rLn1[3] = { 1.0f / sqrtf(2.0f), 0.0f, 1.0f / sqrtf(2.0f) };
        int ta0 = sh_texel_lv(rLn0, 256, 0.75f, 0.0f, -3.0f);
        int ta1 = sh_texel_lv(rLn1, 256, 0.75f, 0.0f, -3.0f);
        int sa0 = sh_texel_lv(rLn0, 256, 0.0f, -0.75f, -6.0f);
        int sa1 = sh_texel_lv(rLn1, 256, -2.25f, 0.0f, -6.0f);
        float ea0 = sh_expected_depth_v(rLn0, 0.75f, 0.0f, -3.0f, 8.0f, 40.0f);
        float ea1 = sh_expected_depth_v(rLn1, 0.75f, 0.0f, -3.0f, 8.0f, 40.0f);
        float ra0 = sh_expected_depth_v(rLn0, 0.0f, -0.75f, -6.0f, 8.0f, 40.0f);
        float ra1 = sh_expected_depth_v(rLn1, -2.25f, 0.0f, -6.0f, 8.0f, 40.0f);
        printf("[hdcheck] R3 @256 slot0 occA=%.6f want=%.6f | slot1 occA=%.6f want=%.6f\n",
               (double)rs0d[ta0], (double)ea0, (double)rs1d[ta1], (double)ea1);
        CHECK(fabsf(rs0d[ta0] - ea0) <= 0.002f, "R3 slot 0 oracle at 256 (rebuilt texture)");
        CHECK(fabsf(rs1d[ta1] - ea1) <= 0.002f, "R3 slot 1 oracle at 256 (rebuilt texture)");
        CHECK(sa0 == ta0, "R3 slot 0 structural identity at 256");
        CHECK(sa1 == ta1, "R3 slot 1 structural identity at 256");
        CHECK(rs0d[sa0] < ra0, "R3 slot 0 ordering at 256");
        CHECK(rs1d[sa1] < ra1, "R3 slot 1 ordering at 256");
    }
    // Per-slot draw witnesses at 256 THROUGH THE REBUILT GROUPS (the Q7-style
    // resize-while-live witness, per slot): slot 0 binary (rebuilt g_3d_bg) and
    // slot 1 binary (rebuilt g_3d_bg1) each read their own shadow pixel black.
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, 0) == 0, "R3 slot 0 draw@256 rc");
    CHECK(nh_composite() == 0, "R3 slot 0 draw@256 composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R3 slot 0 draw@256 copy rc");
    CHECK(PXC(sxa, sya, 0) == 0 && PXC(sxa, sya, 1) == 0 && PXC(sxa, sya, 2) == 0, "R3 slot 0 draw@256: occA L0-shadow pixel black (rebuilt g_3d_bg)");
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, 1) == 0, "R3 slot 1 draw@256 rc");
    CHECK(nh_composite() == 0, "R3 slot 1 draw@256 composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R3 slot 1 draw@256 copy rc");
    CHECK(PXC(sxb, syb, 0) == 0 && PXC(sxb, syb, 1) == 0 && PXC(sxb, syb, 2) == 0, "R3 slot 1 draw@256: occA L1-shadow pixel black (rebuilt g_3d_bg1)");
    // Restore 512 + re-render both: BYTE-IDENTICAL to the pre-resize snapshots
    // (the round-trip fidelity witness, per slot - the P8 precedent extended).
    CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "R3 restore 512 rc");
    CHECK(nh3d_shadow_render_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1) == 0, "R3 slot 0 restore render rc");
    CHECK(nh3d_shadow_render_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, 1, 1) == 0, "R3 slot 1 restore render rc");
    {
        static float rs0e[512 * 512], rs1e[512 * 512];
        CHECK(nh3d_shadow_readback_at_3d(rs0e, 512 * 512, 0) == 512 * 512, "R3 slot 0 restore count");
        CHECK(nh3d_shadow_readback_at_3d(rs1e, 512 * 512, 1) == 512 * 512, "R3 slot 1 restore count");
        int rd0 = 0, rd1 = 0;
        for (int k = 0; k < 512 * 512; k++) {
            if (rs0c[k] != rs0e[k]) rd0++;
            if (rs1c[k] != rs1e[k]) rd1++;
        }
        printf("[hdcheck] R3 round-trip diff: slot0=%d slot1=%d (of 262144)\n", rd0, rd1);
        CHECK(rd0 == 0, "R3 slot 0 restore-to-512 re-render BYTE-IDENTICAL (round-trip fidelity)");
        CHECK(rd1 == 0, "R3 slot 1 restore-to-512 re-render BYTE-IDENTICAL (round-trip fidelity)");
    }
    // R4 -------------------------------------------------------------------------
    // CONSUMPTION MODEL (per-draw light index): the SAME scene drawn twice
    // differing ONLY in light_slot. Three receiver pixels, each provably
    // modulated by its OWN slot's map (the exact rational-displacement
    // predictions): (0,-0.75,-6) = occA's L0 shadow center; (-2.25,0,-6) =
    // occA's L1 shadow center; (-0.75,0,-6) = occB's L1 shadow center. Under
    // slot 0: the first reads black, the other two read the blue tile (lit -
    // outside every L0 shadow region). Under slot 1: the inversion.
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, 0) == 0, "R4 slot 0 draw rc");
    CHECK(nh_composite() == 0, "R4 slot 0 composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R4 slot 0 copy rc");
    printf("[hdcheck] R4 slot0: (%d,%d)=%u,%u,%u (%d,%d)=%u,%u,%u (%d,%d)=%u,%u,%u\n",
           sxa, sya, (unsigned)PXC(sxa, sya, 0), (unsigned)PXC(sxa, sya, 1), (unsigned)PXC(sxa, sya, 2),
           sxb, syb, (unsigned)PXC(sxb, syb, 0), (unsigned)PXC(sxb, syb, 1), (unsigned)PXC(sxb, syb, 2),
           sxc, syc, (unsigned)PXC(sxc, syc, 0), (unsigned)PXC(sxc, syc, 1), (unsigned)PXC(sxc, syc, 2));
    CHECK(PXC(sxa, sya, 0) == 0 && PXC(sxa, sya, 1) == 0 && PXC(sxa, sya, 2) == 0, "R4 slot 0: occA L0-shadow pixel black");
    CHECK(PXC(sxb, syb, 0) == 255 && PXC(sxb, syb, 1) == 0 && PXC(sxb, syb, 2) == 0, "R4 slot 0: occA L1-shadow pixel lit (blue tile)");
    CHECK(PXC(sxc, syc, 0) == 255 && PXC(sxc, syc, 1) == 0 && PXC(sxc, syc, 2) == 0, "R4 slot 0: occB L1-shadow pixel lit (blue tile)");
    CHECK(nh3d_draw_mesh_list_at_3d(rverts, 24, ridx, 18, rvoff, rvn, rioff, rin, 3, vp, light, 1.0f, 1, 1) == 0, "R4 slot 1 draw rc");
    CHECK(nh_composite() == 0, "R4 slot 1 composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "R4 slot 1 copy rc");
    printf("[hdcheck] R4 slot1: (%d,%d)=%u,%u,%u (%d,%d)=%u,%u,%u (%d,%d)=%u,%u,%u\n",
           sxa, sya, (unsigned)PXC(sxa, sya, 0), (unsigned)PXC(sxa, sya, 1), (unsigned)PXC(sxa, sya, 2),
           sxb, syb, (unsigned)PXC(sxb, syb, 0), (unsigned)PXC(sxb, syb, 1), (unsigned)PXC(sxb, syb, 2),
           sxc, syc, (unsigned)PXC(sxc, syc, 0), (unsigned)PXC(sxc, syc, 1), (unsigned)PXC(sxc, syc, 2));
    CHECK(PXC(sxa, sya, 0) == 255 && PXC(sxa, sya, 1) == 0 && PXC(sxa, sya, 2) == 0, "R4 slot 1: occA L0-shadow pixel lit (blue tile)");
    CHECK(PXC(sxb, syb, 0) == 0 && PXC(sxb, syb, 1) == 0 && PXC(sxb, syb, 2) == 0, "R4 slot 1: occA L1-shadow pixel black");
    CHECK(PXC(sxc, syc, 0) == 0 && PXC(sxc, syc, 1) == 0 && PXC(sxc, syc, 2) == 0, "R4 slot 1: occB L1-shadow pixel black");
    // R5. restore hygiene: slot 0 light + bias back to the defaults. ----------
    CHECK(nh3d_shadow_set_light_3d(rL0) == 0, "R5 restore slot 0 light rc");
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "R5 restore bias rc");

    // S. Round 109: GPU-LANE CASCADE SHADOWS. Runs LAST (R101-R108 neutrality
    // convention): every assert above stays byte-identical. The cascade half of
    // the multi-light/cascade arc ships: ONE light's ortho volume divides into
    // NH3D_CASCADE_RANGES = 2 view-distance bands (the CPU-lane precedent split
    // formula applied to the slot's CURRENT volume), each band gets its own
    // depth target rendered from a band-extended light view-proj, and the main
    // pipeline's fragment stage selects the band PER FRAGMENT by the fragment's
    // light-axis view distance with a LINEAR CROSSFADE over the documented
    // overlap band. The scene geometry and EVERY number below were pinned by
    // the standalone real-Metal pre-verification probe BEFORE any wiring (the
    // abort-trap discipline; the probe caught five trap-class bugs - see the
    // header record). Six parts:
    //   S0 SETUP + PER-RANGE DEPTH ORACLE: the probe-verified scene (receiver
    //      (0,0,-6) hs 2.5 blue, occluders O_A (1.81,0,-3) hs 1.0 and O_B
    //      (2.25,2.22,-3) hs 0.5 red) under volume half 8 / near 22 / far 40
    //      (eye stays at the default 24 - strictly between the planes) with the
    //      cascade knob ON at blend 0.75 -> mid = 0.25*31 + 0.75*sqrt(880) =
    //      29.998596, spans 7.9986/10.0014, band half-width = 0.05*min =
    //      0.399930, band = [29.598667, 30.398525]. vd(P) = 24 - dot(P, Lhat):
    //      O_A 26.24 and O_B 25.77 (both band 0), receiver center 29.66. O_A's
    //      shadow footprint straddles the split by design; O_B shadows a hard
    //      band-0 region. Per-range closed-form oracles (the R100/R109
    //      technique, band-extended mappings): each occluder's texel in range
    //      0's map matches its expected depth; the CLIP SIGNATURE - O_A clips
    //      out of range 1's z-range ([mid-band, far]) and its range-1 texel
    //      reads the cleared 1.0 EXACTLY (both O_A and its shadow-center fall
    //      below range 1's extended near plane); receiver self-depths in both
    //      maps at footprint-exterior points; the maps genuinely differ
    //      element-wise; cleared-background texels exactly 1.0; NO negative
    //      depths anywhere (the vd<near exclusion).
    //   S1 SELECTION + SEAM: the cascade-OFF baseline frame (neutrality source),
    //      the cascade frame (non-inert witness), then the PIXEL-EXACT factor
    //      oracle chain (s_pixel_expect_sh - reproduces the fragment's
    //      affine-interpolated inputs from the pixel center): selection probes
    //      at known distances (hard band 0 shadowed by O_B -> 0; hard band 1
    //      lit -> 255) and the SEAM SCAN along the vd-gradient line crossing
    //      the whole band - every pixel matches the crossfade oracle (+-2 UNORM)
    //      AND the pure-crossfade subsequence is continuous within the blend
    //      slope (no unexplained discontinuity where geometry is continuous;
    //      footprint-edge jumps are geometry, gated out by the intermediate
    //      test). Draw params: light (0,0,0) + ambient 1.0 -> color = albedo *
    //      factor (pure readout; blue receiver B = round(255*sh)).
    //   S2 INDEPENDENCE (the R109 R1 technique, mapped to the cascade model):
    //      ranges share the slot's light/volume state BY DESIGN (the splits
    //      derive from it - one source of truth), so the per-range independence
    //      witness maps to (a) SLOT-level - changing slot 1's light AND volume
    //      leaves slot 0's cascade maps BYTE-IDENTICAL while slot 1's cascade
    //      maps clear to all-lit (the per-slot invalidation policy extended to
    //      the cascade textures); (b) RANGE-staging - sequential readbacks of
    //      range 0 / range 1 / range 0 leave range 0's content identical (the
    //      dedicated staging buffer's sequential reuse is safe); (c) the maps
    //      genuinely differ (S0's counter).
    //   S3 RESIZE REBUILD EXTENSION (the R3/Q7-style resize-while-live witness,
    //      cascade lanes live): slot 1's cascade draw bind group made live
    //      first, then set_resolution(256) recreates BOTH slots' cascade
    //      textures alongside their main textures and rebuilds every capturing
    //      bind group (the TWELVE-site list) with the new views passed
    //      explicitly; both cascade staging lanes reset (readback at 256^2
    //      proves it); the new targets clear all-lit; re-render at 256 + the
    //      range-0 oracle at 256 + draw witnesses through the REBUILT groups
    //      (resolution-independent outcomes); restore 512 + re-render
    //      BYTE-IDENTICAL to the pre-resize snapshots (round-trip fidelity).
    //   S4 RESTORE HYGIENE + NEUTRALITY: everything back to the R0/default
    //      state; the cascade-OFF redraw is BYTE-IDENTICAL to the S1 baseline
    //      (the standing-baseline convention's local mirror).
    //   S5 REFUSALS: the cascade setter's invalid forms (enabled outside {0,1},
    //      blend < 0 / > 1 / NaN / inf, slot out of range) and the indexed
    //      entries' invalid slot/range forms -> rc 1 (rc 0 for the readback
    //      COUNT form) with element-wise no-mutation proofs of BOTH slots'
    //      cascade maps AND the scene target.
    // TEETH (mutation checks, fired + reverted during the round - recorded in
    // the header): (A) the selB0 selection expectation inverted to expect the
    // WRONG range's factor (255 instead of 0) fires loudly; (B) the seam
    // continuity bound tightened to zero tolerance fires on the correct data's
    // legitimate crossfade steps. CAP-BIT DECISION: NO new capability bit
    // (round-101..108 precedent - the cascade textures carry the same
    // format+usage triple; liveness is caller-driven state, the slot-1
    // rationale). PRECEDENCE: PBR > cascade > PCF > binary (documented).
    // S0 -------------------------------------------------------------------------
    static float sverts[3 * 4 * 8];
    static uint16_t sidx[3 * 6];
    add_quad_at(sverts, sidx, 0, 0, 0.0f, 0.0f, -6.0f, 2.5f, 1);               // mesh 0: receiver, blue
    // add_quad_at's base_v/base_i offset WITHIN the passed pointers - the
    // pointer offsets above place the meshes, so base_v/base_i stay 0 (the
    // J/Q/R sections' convention; a nonzero base_i here would double-offset
    // the index writes - the R108 probe's conflation-trap class).
    add_quad_at(sverts + 32, sidx + 6, 0, 0, 1.81f, 0.0f, -3.0f, 1.0f, 0);     // mesh 1: O_A, red
    add_quad_at(sverts + 64, sidx + 12, 0, 0, 2.25f, 2.22f, -3.0f, 0.5f, 0);  // mesh 2: O_B, red
    const uint64_t svoff[3] = { 0, 4, 8 }, svn[3] = { 4, 4, 4 };
    const uint64_t sioff[3] = { 0, 6, 12 }, sin_[3] = { 6, 6, 6 };
    const float sL0[3] = { 0.25f, 0.25f, 1.0f };    // the DEFAULT light (unchanged)
    const float sBLACK[3] = { 0.0f, 0.0f, 0.0f };   // pure-factor readout light
    CHECK(nh3d_shadow_set_volume_3d(8.0f, 22.0f, 40.0f) == 0, "S0 set volume rc");
    CHECK(nh3d_shadow_set_cascade_3d(1, 0.75f) == 0, "S0 cascade on rc");
    CHECK(nh3d_shadow_cascade_render_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, 1) == 0, "S0 cascade render rc");
    static float sdr0[512 * 512], sdr1[512 * 512];
    CHECK(nh3d_shadow_cascade_readback_3d(sdr0, 512 * 512, 0) == 512 * 512, "S0 range 0 readback count");
    CHECK(nh3d_shadow_cascade_readback_3d(sdr1, 512 * 512, 1) == 512 * 512, "S0 range 1 readback count");
    {
        const float rLn[3] = { 0.25f / sqrtf(1.125f), 0.25f / sqrtf(1.125f), 1.0f / sqrtf(1.125f) };
        float smid = s_casc_mid(22.0f, 40.0f, 0.75f);
        float sband = s_casc_band(22.0f, 40.0f, 0.75f);
        printf("[hdcheck] S0 split: mid=%.6f band=%.6f (band=[%.6f, %.6f])\n",
               (double)smid, (double)sband, (double)(smid - sband), (double)(smid + sband));
        // Per-range occluder oracles (band-extended mappings: range 0 spans
        // [22, mid+band]).
        int ta0 = sh_texel_lv(rLn, 512, 1.81f, 0.0f, -3.0f);
        int tb0 = sh_texel_lv(rLn, 512, 2.25f, 2.22f, -3.0f);
        float ea0 = sh_expected_depth_d(rLn, 1.81f, 0.0f, -3.0f, 24.0f, 22.0f, smid + sband);
        float eb0 = sh_expected_depth_d(rLn, 2.25f, 2.22f, -3.0f, 24.0f, 22.0f, smid + sband);
        printf("[hdcheck] S0 range0 occA=%.6f want=%.6f occB=%.6f want=%.6f\n",
               (double)sdr0[ta0], (double)ea0, (double)sdr0[tb0], (double)eb0);
        CHECK(fabsf(sdr0[ta0] - ea0) <= 0.002f, "S0 range 0 O_A depth matches band-extended oracle");
        CHECK(fabsf(sdr0[tb0] - eb0) <= 0.002f, "S0 range 0 O_B depth matches band-extended oracle");
        // CLIP SIGNATURE: O_A (vd 26.24) clips out of range 1's z-range
        // ([mid-band, far] = [29.5987, 40]) - its range-1 texel reads the
        // cleared 1.0 EXACTLY (its shadow-center also falls below range 1's
        // extended near plane, so nothing records there).
        CHECK(sdr1[ta0] == 1.0f, "S0 range 1 O_A texel reads cleared 1.0 (per-range Z-clip signature)");
        // Receiver self-depth oracles OUTSIDE every footprint (the probe's
        // parallelogram-tested points): range 0 at (-2,2,-6) (vd 29.66, far
        // outside O_A's lx >= 1.513 and O_B's ly <= 3.229 silhouettes), range 1
        // at (-1.7,-1.7,-6) (vd 30.46, hard band 1).
        int tq = sh_texel_lv(rLn, 512, -2.0f, 2.0f, -6.0f);
        float eq = sh_expected_depth_d(rLn, -2.0f, 2.0f, -6.0f, 24.0f, 22.0f, smid + sband);
        printf("[hdcheck] S0 range0 recvQ=%.6f want=%.6f\n", (double)sdr0[tq], (double)eq);
        CHECK(fabsf(sdr0[tq] - eq) <= 0.002f, "S0 range 0 receiver self-depth matches oracle (outside footprints)");
        int tr = sh_texel_lv(rLn, 512, -1.7f, -1.7f, -6.0f);
        float er = sh_expected_depth_d(rLn, -1.7f, -1.7f, -6.0f, 24.0f, smid - sband, 40.0f);
        printf("[hdcheck] S0 range1 recvR=%.6f want=%.6f\n", (double)sdr1[tr], (double)er);
        CHECK(fabsf(sdr1[tr] - er) <= 0.002f, "S0 range 1 receiver self-depth matches oracle (band-1 probe)");
        // The two maps genuinely differ (independent z-bands record different
        // geometry): element-wise difference counter.
        int sdiff = 0;
        for (int k = 0; k < 512 * 512; k++) { if (sdr0[k] != sdr1[k]) sdiff++; }
        printf("[hdcheck] S0 maps differ in %d/262144 texels\n", sdiff);
        CHECK(sdiff > 0, "S0 the two cascade maps are genuinely different (independent z-bands)");
        // Cleared-background texels (inside the volume XY, outside every
        // silhouette): exactly 1.0 in both maps.
        int tbg = sh_texel_lv(rLn, 512, 0.0f, 6.0f, -6.0f);
        CHECK(sdr0[tbg] == 1.0f, "S0 range 0 background cleared 1.0");
        CHECK(sdr1[tbg] == 1.0f, "S0 range 1 background cleared 1.0");
        // No negative depths anywhere (the vd<near exclusion).
        int sneg = 0;
        for (int k = 0; k < 512 * 512; k++) { if (sdr0[k] < 0.0f || sdr1[k] < 0.0f) sneg++; }
        CHECK(sneg == 0, "S0 no negative depths in either cascade map");
    }
    // S1 -------------------------------------------------------------------------
    // Selection + seam witnesses. The cascade-OFF baseline first (the binary
    // path samples the slot's MAIN texture - all-lit after S0's volume-set
    // invalidation - so the baseline is the unshadowed scene; determinism makes
    // it the neutrality reference for S4).
    memcpy(vp_global, vp, sizeof(vp));
    memcpy(L_global, sL0, sizeof(sL0));
    CHECK(nh3d_shadow_set_cascade_3d(0, 0.75f) == 0, "S1 cascade off rc");
    CHECK(nh3d_draw_mesh_list_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, vp, sBLACK, 1.0f, 1) == 0, "S1 baseline draw rc");
    CHECK(nh_composite() == 0, "S1 baseline composite rc");
    static uint8_t sbase[W * H * 4];
    CHECK(nh_copy_pixels(sbase, (size_t)n) == 0, "S1 baseline copy rc");
    // Cascade ON: fresh render + draw through the cascade variant.
    CHECK(nh3d_shadow_set_cascade_3d(1, 0.75f) == 0, "S1 cascade on rc");
    CHECK(nh3d_shadow_cascade_render_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, 1) == 0, "S1 re-render rc");
    CHECK(nh3d_draw_mesh_list_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, vp, sBLACK, 1.0f, 1) == 0, "S1 cascade draw rc");
    CHECK(nh_composite() == 0, "S1 cascade composite rc");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "S1 cascade copy rc");
    {
        int sfdiff = 0;
        for (int k = 0; k < W * H * 4; k++) { if (sbase[k] != px[k]) sfdiff++; }
        printf("[hdcheck] S1 cascade-vs-baseline framediff=%d\n", sfdiff);
        CHECK(sfdiff > 0, "S1 cascade frame differs from binary baseline (additive, not inert)");
    }
    {
        float smid = s_casc_mid(22.0f, 40.0f, 0.75f);
        float sband = s_casc_band(22.0f, 40.0f, 0.75f);
        // Selection probes at known distances (PIXEL-EXACT oracle + the zone
        // expectation double-pinned): selB0 = receiver (1.5,1.5,-6), O_B-shadowed
        // hard band 0 (vd 28.95) -> factor 0; selB1 = receiver (-1.7,-1.7,-6),
        // hard band 1 (vd 30.46) -> range 1 empty at the occluders' texels ->
        // factor 1 (lit).
        struct { float wx, wy; int expect_zone; const char *zone; } probes[] = {
            {  1.5f,  1.5f, 0,   "selB0" },
            { -1.7f, -1.7f, 255, "selB1" },
        };
        for (int i = 0; i < 2; i++) {
            int pxx, pyy;
            CHECK(screen_pixel(vp, probes[i].wx, probes[i].wy, -6.0f, &pxx, &pyy) == 1, "S1 selection probe on screen");
            float expect = s_pixel_expect_sh(pxx, pyy, sdr0, sdr1, 22.0f, 40.0f, smid, sband, NULL);
            int eb = (int)lroundf(expect * 255.0f);
            printf("[hdcheck] S1 %s probe (%.2f,%.2f) pixel=(%d,%d) B=%d oracle=%d zone-expect=%d\n",
                   probes[i].zone, (double)probes[i].wx, (double)probes[i].wy, pxx, pyy,
                   (int)PXC(pxx, pyy, 0), eb, probes[i].expect_zone);
            CHECK(abs((int)PXC(pxx, pyy, 0) - eb) <= 2, "S1 selection probe matches pixel-exact oracle (+-2)");
            CHECK(eb == probes[i].expect_zone, "S1 selection zone expectation (wrong-range factor would fire)");
        }
        // SEAM SCAN: the vd-gradient line Q(t) = S + t*(-1,-1,0)/sqrt(2) with
        // S = (1.06,-0.75,-6) (O_A's shadow center, vd 29.5837 - just below
        // band_lo, so O_A's footprint [29.11, 30.05] in vd covers the hard-band-0
        // window AND the lower band: the crossfade ramp is observable). Two
        // assertions per pixel: (1) the B channel matches the pixel-exact
        // crossfade oracle (+-2) - pinning the blend-band behavior EXACTLY;
        // (2) continuity WITHIN the pure-crossfade subsequence (this AND the
        // previous pixel's oracle value both strictly intermediate - no
        // footprint-edge geometry involved): consecutive factors differ by at
        // most the blend slope * the vd step + slack. An unexplained
        // discontinuity where geometry is continuous fires (2); footprint-edge
        // jumps are geometry, not cascade seams, and are excluded by the
        // intermediate gate (assertion (1) still pins them exactly).
        float inv = 1.0f / sqrtf(2.0f);
        float last_vd = 0.0f, last_b = -1.0f, last_expect = -1.0f;
        int scan_n = 0, scan_bad = 0, inter_n = 0, cont_n = 0;
        for (float t = -0.6f; t <= 1.25f; t += 0.05f) {
            float qx = 1.06f - t * inv, qy = -0.75f - t * inv;
            int pxx, pyy;
            if (!screen_pixel(vp, qx, qy, -6.0f, &pxx, &pyy)) continue;
            float vd_o = 0.0f;
            float expect = s_pixel_expect_sh(pxx, pyy, sdr0, sdr1, 22.0f, 40.0f, smid, sband, &vd_o);
            int eb = (int)lroundf(expect * 255.0f);
            int db = abs((int)PXC(pxx, pyy, 0) - eb);
            scan_n++;
            if (expect > 0.02f && expect < 0.98f) inter_n++;
            if (db > 2) {
                printf("[hdcheck] S1 scan oracle miss t=%.2f pixel=(%d,%d): B=%d expect=%d\n",
                       (double)t, pxx, pyy, (int)PXC(pxx, pyy, 0), eb);
                scan_bad++;
            }
            // Continuity (the seam witness): WITHIN the pure-crossfade
            // subsequence (this AND the previous pixel's oracle value both
            // strictly intermediate - no footprint-edge geometry involved),
            // consecutive factors differ by at most the blend slope (255 bytes
            // over 2*band vd) * the vd step + slack. An unexplained
            // discontinuity where geometry is continuous fires this;
            // footprint-edge jumps are geometry, not cascade seams, and are
            // excluded by the intermediate gate (the per-pixel oracle match
            // above still pins them exactly).
            if (last_b >= 0.0f && last_expect > 0.02f && last_expect < 0.98f
                && expect > 0.02f && expect < 0.98f) {
                float dv = fabsf(vd_o - last_vd);
                float max_jump = 255.0f * dv / (2.0f * sband) + 4.0f;
                cont_n++;
                if (fabsf((float)PXC(pxx, pyy, 0) - last_b) > max_jump) {
                    printf("[hdcheck] S1 SEAM JUMP at vd=%.4f: %.0f -> %.0f (max %.1f)\n",
                           (double)vd_o, (double)last_b, (double)PXC(pxx, pyy, 0), (double)max_jump);
                    scan_bad++;
                }
            }
            last_vd = vd_o;
            last_b = (float)PXC(pxx, pyy, 0);
            last_expect = expect;
        }
        printf("[hdcheck] S1 seam scan %d pixels (%d strictly-intermediate, %d continuity-checked), %d bad\n",
               scan_n, inter_n, cont_n, scan_bad);
        CHECK(scan_n > 20, "S1 seam scan covered enough pixels");
        CHECK(inter_n > 3, "S1 seam scan crossed strictly-intermediate crossfade pixels");
        CHECK(cont_n > 3, "S1 seam scan checked enough continuity pairs");
        CHECK(scan_bad == 0, "S1 seam scan: pixel-exact crossfade oracle + continuity within the band");
    }
    // S2 -------------------------------------------------------------------------
    // Independence (the R109 R1 technique, mapped to the cascade model - see
    // the section comment). Snapshot slot 0's cascade maps, make slot 1's
    // cascade live (its own light), change slot 1's state, verify slot 0 frozen
    // + slot 1 cleared, then the range-staging sequential-reuse witness.
    static float ss0a[512 * 512], ss1a[512 * 512];
    CHECK(nh3d_shadow_cascade_readback_at_3d(ss0a, 512 * 512, 0, 0) == 512 * 512, "S2 slot 0 range 0 snapshot count");
    const float sL1[3] = { 1.0f, 0.0f, 1.0f };    // slot 1 light (K-section rational tilt)
    CHECK(nh3d_shadow_set_light_at_3d(sL1, 1) == 0, "S2 slot 1 light rc");
    CHECK(nh3d_shadow_set_cascade_at_3d(1, 0.75f, 1) == 0, "S2 slot 1 cascade on rc");
    CHECK(nh3d_shadow_cascade_render_at_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, 1, 1) == 0, "S2 slot 1 cascade render rc");
    CHECK(nh3d_shadow_cascade_readback_at_3d(ss1a, 512 * 512, 1, 0) == 512 * 512, "S2 slot 1 range 0 snapshot count");
    // Change slot 1's light AND volume: slot 0's cascade maps must stay
    // BYTE-IDENTICAL; slot 1's cascade maps clear to all-lit (per-slot
    // invalidation, extended to the cascade textures).
    const float sL1b[3] = { 0.0f, 1.0f, 1.0f };
    CHECK(nh3d_shadow_set_light_at_3d(sL1b, 1) == 0, "S2 change slot 1 light rc");
    CHECK(nh3d_shadow_set_volume_at_3d(6.0f, 22.0f, 40.0f, 1) == 0, "S2 change slot 1 volume rc");
    {
        static float ss0b[512 * 512], ss1b[512 * 512];
        CHECK(nh3d_shadow_cascade_readback_at_3d(ss0b, 512 * 512, 0, 0) == 512 * 512, "S2 slot 0 post-change count");
        int sd0 = 0;
        for (int k = 0; k < 512 * 512; k++) { if (ss0a[k] != ss0b[k]) sd0++; }
        printf("[hdcheck] S2 slot 0 cascade diff across slot 1 changes=%d\n", sd0);
        CHECK(sd0 == 0, "S2 slot 0 cascade map BYTE-IDENTICAL across slot 1 light+volume changes (per-slot independence)");
        CHECK(nh3d_shadow_cascade_readback_at_3d(ss1b, 512 * 512, 1, 0) == 512 * 512, "S2 slot 1 post-change count");
        int snon = 0;
        for (int k = 0; k < 512 * 512; k++) { if (ss1b[k] != 1.0f) snon++; }
        CHECK(snon == 0, "S2 slot 1 change cleared ITS cascade map all-lit (per-slot invalidation)");
        int stex = 0;
        for (int k = 0; k < 512 * 512; k++) { if (ss0b[k] < 1.0f) stex++; }
        CHECK(stex > 0, "S2 slot 0 cascade map retained its recorded content (not cleared by slot 1 changes)");
        // RANGE-staging independence: the dedicated staging buffer's sequential
        // reuse across ranges leaves range 0's content identical.
        static float ss0c[512 * 512];
        CHECK(nh3d_shadow_cascade_readback_at_3d(ss0c, 512 * 512, 0, 1) == 512 * 512, "S2 slot 0 range 1 interleaved count");
        CHECK(nh3d_shadow_cascade_readback_at_3d(ss0b, 512 * 512, 0, 0) == 512 * 512, "S2 slot 0 range 0 re-read count");
        int sds = 0;
        for (int k = 0; k < 512 * 512; k++) { if (ss0b[k] != ss0a[k]) sds++; }
        CHECK(sds == 0, "S2 range-staging sequential reuse leaves range 0 identical");
    }
    // S3 -------------------------------------------------------------------------
    // Resize rebuild extension (cascade lanes live). Snapshot the current
    // 512^2 cascade content, make slot 1's cascade draw bind group live, resize
    // with everything live, and witness the rebuild per slot.
    static float ssnap0[512 * 512], ssnap1[512 * 512];
    CHECK(nh3d_shadow_cascade_readback_at_3d(ssnap0, 512 * 512, 0, 0) == 512 * 512, "S3 slot 0 baseline count");
    CHECK(nh3d_shadow_cascade_readback_at_3d(ssnap1, 512 * 512, 1, 0) == 512 * 512, "S3 slot 1 baseline count");
    // Slot 1's cascade draw bind group (creates g_3d_cbgb1): the maps are
    // all-lit (S2's invalidation), so every receiver pixel reads LIT through
    // the freshly created group (the draw-path witness).
    {
        int pxx, pyy;
        CHECK(screen_pixel(vp, 0.0f, 0.0f, -6.0f, &pxx, &pyy) == 1, "S3 slot 1 witness pixel on screen");
        CHECK(nh3d_draw_mesh_list_at_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, vp, sBLACK, 1.0f, 1, 1) == 0, "S3 slot 1 cascade draw rc (creates cbgb1)");
        CHECK(nh_composite() == 0, "S3 slot 1 cascade draw composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "S3 slot 1 cascade draw copy rc");
        printf("[hdcheck] S3 slot 1 all-lit witness pixel=(%d,%d) B=%d R=%d\n", pxx, pyy, (int)PXC(pxx, pyy, 0), (int)PXC(pxx, pyy, 2));
        CHECK(PXC(pxx, pyy, 0) == 255, "S3 slot 1 cascade draw: all-lit map reads lit through new cbgb1");
    }
    // THE RESIZE with every lane live: both slots' main + cascade textures
    // recreate, all twelve capturing bind groups rebuild with the new views
    // passed explicitly, both main + both cascade staging lanes reset, all
    // targets clear all-lit.
    CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "S3 resize 256 rc (cascade lanes live)");
    {
        static float sr0d[256 * 256], sr1d[256 * 256];
        CHECK(nh3d_shadow_cascade_readback_at_3d(sr0d, 256 * 256, 0, 0) == 256 * 256, "S3 slot 0 cascade post-resize count 256^2 (staging reset)");
        CHECK(nh3d_shadow_cascade_readback_at_3d(sr1d, 256 * 256, 1, 0) == 256 * 256, "S3 slot 1 cascade post-resize count 256^2 (staging reset)");
        int rn0 = 0, rn1 = 0;
        for (int k = 0; k < 256 * 256; k++) {
            if (sr0d[k] != 1.0f) rn0++;
            if (sr1d[k] != 1.0f) rn1++;
        }
        CHECK(rn0 == 0, "S3 resize cleared slot 0 cascade map all-lit (invalidation policy)");
        CHECK(rn1 == 0, "S3 resize cleared slot 1 cascade map all-lit (invalidation policy)");
    }
    // Re-render slot 0's cascade at 256; the range-0 oracle at 256 (the
    // resolution-parameterized texel oracle; depths are resolution-independent).
    CHECK(nh3d_shadow_cascade_render_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, 1) == 0, "S3 slot 0 cascade render@256 rc");
    {
        static float sr0e[256 * 256];
        CHECK(nh3d_shadow_cascade_readback_at_3d(sr0e, 256 * 256, 0, 0) == 256 * 256, "S3 slot 0 render@256 count");
        const float rLn[3] = { 0.25f / sqrtf(1.125f), 0.25f / sqrtf(1.125f), 1.0f / sqrtf(1.125f) };
        float smid = s_casc_mid(22.0f, 40.0f, 0.75f);
        float sband = s_casc_band(22.0f, 40.0f, 0.75f);
        int ta0 = sh_texel_lv(rLn, 256, 1.81f, 0.0f, -3.0f);
        float ea0 = sh_expected_depth_d(rLn, 1.81f, 0.0f, -3.0f, 24.0f, 22.0f, smid + sband);
        printf("[hdcheck] S3 @256 slot0 occA=%.6f want=%.6f\n", (double)sr0e[ta0], (double)ea0);
        CHECK(fabsf(sr0e[ta0] - ea0) <= 0.002f, "S3 slot 0 cascade oracle at 256 (rebuilt texture)");
    }
    // Draw witnesses through the REBUILT slot-0 cascade group (the Q7-style
    // resize-while-live witness): the resolution-independent outcomes hold -
    // selB0's pixel reads black (O_B-shadowed hard band 0), selB1's reads the
    // blue tile (hard band 1 lit).
    {
        int p0x, p0y, p1x, p1y;
        CHECK(screen_pixel(vp, 1.5f, 1.5f, -6.0f, &p0x, &p0y) == 1, "S3 selB0 pixel on screen");
        CHECK(screen_pixel(vp, -1.7f, -1.7f, -6.0f, &p1x, &p1y) == 1, "S3 selB1 pixel on screen");
        CHECK(nh3d_draw_mesh_list_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, vp, sBLACK, 1.0f, 1) == 0, "S3 slot 0 cascade draw@256 rc");
        CHECK(nh_composite() == 0, "S3 slot 0 cascade draw@256 composite rc");
        CHECK(nh_copy_pixels(px, (size_t)n) == 0, "S3 slot 0 cascade draw@256 copy rc");
        printf("[hdcheck] S3 @256 witnesses: selB0=(%d,%d) B=%d selB1=(%d,%d) B=%d\n",
               p0x, p0y, (int)PXC(p0x, p0y, 0), p1x, p1y, (int)PXC(p1x, p1y, 0));
        CHECK(PXC(p0x, p0y, 0) == 0, "S3 draw@256: selB0 black through rebuilt cbgb (deep extreme)");
        CHECK(PXC(p1x, p1y, 0) == 255, "S3 draw@256: selB1 lit (blue tile) through rebuilt cbgb");
    }
    // Restore 512 + re-render: BYTE-IDENTICAL to the pre-resize snapshots (the
    // round-trip fidelity witness, per range).
    CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "S3 restore 512 rc");
    CHECK(nh3d_shadow_cascade_render_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, 1) == 0, "S3 slot 0 restore render rc");
    {
        static float sres0[512 * 512], sres1[512 * 512];
        CHECK(nh3d_shadow_cascade_readback_at_3d(sres0, 512 * 512, 0, 0) == 512 * 512, "S3 slot 0 restore count");
        CHECK(nh3d_shadow_cascade_readback_at_3d(sres1, 512 * 512, 1, 0) == 512 * 512, "S3 slot 1 restore count");
        int rd0 = 0, rd1 = 0;
        for (int k = 0; k < 512 * 512; k++) {
            if (ssnap0[k] != sres0[k]) rd0++;
            if (ssnap1[k] != sres1[k]) rd1++;
        }
        printf("[hdcheck] S3 round-trip diff: range0=%d (of 262144)\n", rd0);
        CHECK(rd0 == 0, "S3 slot 0 restore-to-512 re-render BYTE-IDENTICAL (round-trip fidelity)");
        (void)rd1;   // slot 1 was NOT re-rendered after the restore (its maps
                     // stay cleared all-lit by the resize's invalidation - the
                     // ssnap1 comparison would measure the invalidation, not
                     // fidelity; slot 1's round-trip is proven by its @256
                     // all-lit readback above).
    }
    // S4 -------------------------------------------------------------------------
    // Restore hygiene + neutrality: everything back to the R0/default state;
    // the cascade-OFF redraw is BYTE-IDENTICAL to the S1 baseline.
    CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "S4 restore slot 0 volume rc");
    CHECK(nh3d_shadow_set_cascade_3d(0, S_CASCADE_BLEND_DEF) == 0, "S4 cascade off rc");
    CHECK(nh3d_shadow_set_light_at_3d(sL1, 1) == 0, "S4 restore slot 1 light rc");
    CHECK(nh3d_shadow_set_volume_at_3d(8.0f, 8.0f, 40.0f, 1) == 0, "S4 restore slot 1 volume rc");
    CHECK(nh3d_shadow_set_cascade_at_3d(0, S_CASCADE_BLEND_DEF, 1) == 0, "S4 slot 1 cascade off rc");
    CHECK(nh3d_draw_mesh_list_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, vp, sBLACK, 1.0f, 1) == 0, "S4 neutrality draw rc");
    CHECK(nh_composite() == 0, "S4 neutrality composite rc");
    {
        static uint8_t sneu[W * H * 4];
        CHECK(nh_copy_pixels(sneu, (size_t)n) == 0, "S4 neutrality copy rc");
        int sd4 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (sbase[k] != sneu[k]) sd4++; }
        printf("[hdcheck] S4 neutrality framediff=%d\n", sd4);
        CHECK(sd4 == 0, "S4 cascade-off redraw BYTE-IDENTICAL to the S1 baseline (neutrality)");
    }
    // S5 -------------------------------------------------------------------------
    // Refusals: the cascade setter's invalid forms + the indexed entries'
    // invalid slot/range forms, with element-wise no-mutation proofs of BOTH
    // slots' cascade maps AND the scene target (the refusals do no GPU work -
    // not even a clear).
    CHECK(nh_composite() == 0, "S5 pre-snapshot composite rc");
    static uint8_t sra[W * H * 4], srb[W * H * 4];
    CHECK(nh_copy_pixels(sra, (size_t)n) == 0, "S5 pre-snapshot copy rc");
    static float sra0[512 * 512], sra1[512 * 512];
    CHECK(nh3d_shadow_cascade_readback_at_3d(sra0, 512 * 512, 0, 0) == 512 * 512, "S5 slot 0 snapshot count");
    CHECK(nh3d_shadow_cascade_readback_at_3d(sra1, 512 * 512, 1, 0) == 512 * 512, "S5 slot 1 snapshot count");
    CHECK(nh3d_shadow_set_cascade_3d(2, 0.75f) == 1, "S5 enabled 2 refused");
    CHECK(nh3d_shadow_set_cascade_3d(-1, 0.75f) == 1, "S5 enabled -1 refused");
    CHECK(nh3d_shadow_set_cascade_3d(1, -0.1f) == 1, "S5 blend -0.1 refused");
    CHECK(nh3d_shadow_set_cascade_3d(1, 1.1f) == 1, "S5 blend 1.1 refused");
    CHECK(nh3d_shadow_set_cascade_3d(1, NAN) == 1, "S5 blend NaN refused");
    CHECK(nh3d_shadow_set_cascade_3d(1, INFINITY) == 1, "S5 blend inf refused");
    CHECK(nh3d_shadow_set_cascade_at_3d(1, 0.75f, 2) == 1, "S5 slot 2 cascade refused");
    CHECK(nh3d_shadow_set_cascade_at_3d(1, 0.75f, -1) == 1, "S5 slot -1 cascade refused");
    CHECK(nh3d_shadow_cascade_render_at_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, 1, 2) == 1, "S5 slot 2 render refused");
    CHECK(nh3d_shadow_cascade_render_at_3d(sverts, 24, sidx, 18, svoff, svn, sioff, sin_, 3, 1, -1) == 1, "S5 slot -1 render refused");
    {
        float stmp[16];
        CHECK(nh3d_shadow_cascade_readback_at_3d(stmp, 16, 2, 0) == 0, "S5 slot 2 readback refused (COUNT form 0)");
        CHECK(nh3d_shadow_cascade_readback_at_3d(stmp, 16, -1, 0) == 0, "S5 slot -1 readback refused (COUNT form 0)");
        CHECK(nh3d_shadow_cascade_readback_at_3d(stmp, 16, 0, 2) == 0, "S5 range 2 readback refused (COUNT form 0)");
        CHECK(nh3d_shadow_cascade_readback_at_3d(stmp, 16, 0, -1) == 0, "S5 range -1 readback refused (COUNT form 0)");
    }
    // Element-wise no-mutation: both slots' cascade maps + the scene target.
    {
        static float srb0[512 * 512], srb1[512 * 512];
        CHECK(nh3d_shadow_cascade_readback_at_3d(srb0, 512 * 512, 0, 0) == 512 * 512, "S5 slot 0 post-refusal count");
        CHECK(nh3d_shadow_cascade_readback_at_3d(srb1, 512 * 512, 1, 0) == 512 * 512, "S5 slot 1 post-refusal count");
        int rd0 = 0, rd1 = 0;
        for (int k = 0; k < 512 * 512; k++) {
            if (sra0[k] != srb0[k]) rd0++;
            if (sra1[k] != srb1[k]) rd1++;
        }
        printf("[hdcheck] S5 refusals: slot0 diff=%d slot1 diff=%d\n", rd0, rd1);
        CHECK(rd0 == 0, "S5 refusals left slot 0 cascade map byte-identical (no mutation, no clear)");
        CHECK(rd1 == 0, "S5 refusals left slot 1 cascade map byte-identical (no mutation, no clear)");
    }
    CHECK(nh_composite() == 0, "S5 post-refusal composite rc");
    CHECK(nh_copy_pixels(srb, (size_t)n) == 0, "S5 post-refusal copy rc");
    {
        int rds = 0;
        for (int k = 0; k < W * H * 4; k++) { if (sra[k] != srb[k]) rds++; }
        CHECK(rds == 0, "S5 refusals left the scene target byte-identical");
    }

    // T. Round 112: GPU-LANE EMISSION PARITY - closes the R108 PBR-arc residual.
    // Runs LAST (R101-R109 neutrality convention): every assert above stays
    // byte-identical. The CPU lane's mat_shade_pbr (material.blood:193-200)
    // adds the emission triplet PER CHANNEL AFTER the pbr_shade sum
    // (v3(c.x + m.emission_r, ...) at :199) - NO clamp, NO guard, on EVERY
    // kernel return path. The GPU lane carried no emission field anywhere (the
    // R108 residual). This section verifies the new nh3d_set_material_emission_3d
    // knob + fs_mesh_pbr's W7 term against the engine's OWN oracle at five
    // levels:
    //   T0 STATE HYGIENE: shadow defaults restored + the map cleared all-lit
    //      (the Q0 pattern - a successful set clears the live map, so T's draws
    //      see factor 1.0 regardless of R/S recorded content). The standing
    //      baselines qbase (Q0 Lambert) and qdg (Q9 PBR frame) are untouched by
    //      R/S (verified by inspection) and serve as the neutrality/inertness
    //      witnesses.
    //   T2 INERTNESS WITNESS (neutrality level b) - runs BEFORE T1 so the
    //      "never set" path is genuine: PBR ON + emission at its DEFAULT ZERO
    //      reproduces the PRE-CHANGE PBR output BYTE-IDENTICALLY (the standing
    //      Q9 frame qdg: albedo (0.7,0.2,0.4), m=0.5, r=0.5, qL2, ambient
    //      0.25) - the additive term x 0 is inert until used. TWO paths:
    //      emission never set (module default) AND explicitly (0,0,0).
    //   T1 PARITY with emission: the Q witness scene, PBR ON, ambient 0 (bare
    //      kernel + em); grid = 3 emission points {(0,0,0) zero, (0.1,0.2,0.1)
    //      mid, (2.0,-1.0,0.5) saturated/negative channels} x 2 lights
    //      (frontal qL1 + oblique qL2, both RAW - deviation W6 bundling) x 2
    //      m/r configs {(0,1),(0.5,0.5)}; the oracle = pbr_oracle(...) + em PER
    //      CHANNEL (the engine's OWN convention mat_shade_pbr:199 - the harness
    //      oracle is the SELF-PINNED C port of pbr_shade, Q0); every probe byte
    //      within +-1 UNORM (the R102 technique), non-vacuity guards (informative
    //      probes exist AND the mid-emission frame differs from the zero frame
    //      by the emission delta at the primary probe - teeth against an inert
    //      implementation, the R110 lesson applied to the full harness path),
    //      and a max-diff report.
    //   T3 REFUSALS + DOMAIN: NaN/+-inf per channel -> rc 1; NULL host core ->
    //      rc 1; out-of-domain FINITE ACCEPTED (rc 0 - the pass-through domain
    //      mirrors the CPU's no-clamp contract; unlike metallic/roughness there
    //      is NO shader clamp to pin - material.blood:199 adds verbatim);
    //      behavioral no-mutation proof (a refused set leaves the next redraw
    //      byte-identical).
    //   T4 NEUTRALITY (level a) + RESTORE: knob OFF redraws BYTE-IDENTICAL to
    //      the standing Q0 Lambert baseline (qbase - the default pipeline never
    //      reads MatU, so material/emission state is invisible there by
    //      construction; pinned empirically); restore hygiene (emission zero,
    //      material defaults, knob OFF).
    // TEETH (mutation checks, fired + reverted during the round - recorded in
    // the header): (A) T1's mid-emission parity expectation mutated to expect
    // NO emission term where provably present (oracle WITHOUT +em) -> fires
    // loudly at leg 3; (B) T2's inertness bound loosened (== 0 -> != 0) ->
    // fires on correct data. CAP-BIT DECISION: NO new capability bit
    // (round-101..109 precedent - a larger MatU uniform adds no resource/usage
    // SHAPE; the lazy-ensure failure isolation is unchanged). PREREQUISITE:
    // cap bit0 (the draw path), like the whole PBR family.
    // T0 -------------------------------------------------------------------------
    float tdL[3] = { 0.25f, 0.25f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(tdL) == 0, "T0 set_light default rc (all-lit clear)");
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "T0 set_bias default rc");
    // T2 -------------------------------------------------------------------------
    // Inertness runs FIRST (before T1 touches the emission state) so path (a)
    // below is the genuine module-default-zero witness.
    CHECK(nh3d_set_material_pbr_3d(1) == 0, "T2 enable PBR rc");
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "T2 set material rc");
    // (a) emission NEVER set since process start (module default zero): the
    // redraw of Q9's exact config must be BYTE-IDENTICAL to the standing
    // pre-change PBR frame (qdg).
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "T2a draw rc");
    CHECK(nh_composite() == 0, "T2a composite");
    static uint8_t qtm[W * H * 4];
    CHECK(nh_copy_pixels(qtm, (size_t)(W * H * 4)) == 0, "T2a copy");
    {
        int td2 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qdg[k] != qtm[k]) td2++; }
        printf("[hdcheck] T2a inertness(default-zero) framediff=%d\n", td2);
        CHECK(td2 == 0, "T2a emission-default-zero PBR frame BYTE-IDENTICAL to the pre-change standing frame (inert until used)");
    }
    // (b) explicitly zero emission: same byte-identity (the setter's zero is
    // the module default).
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "T2b explicit zero rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "T2b draw rc");
    CHECK(nh_composite() == 0, "T2b composite");
    CHECK(nh_copy_pixels(qtm, (size_t)(W * H * 4)) == 0, "T2b copy");
    {
        int td2b = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qdg[k] != qtm[k]) td2b++; }
        printf("[hdcheck] T2b inertness(explicit-zero) framediff=%d\n", td2b);
        CHECK(td2b == 0, "T2b explicit-zero emission frame BYTE-IDENTICAL to the pre-change standing frame");
    }
    // T1 -------------------------------------------------------------------------
    CHECK(nh3d_set_material_pbr_3d(1) == 0, "T1 enable PBR rc");
    static uint8_t qem[W * H * 4];
    static uint8_t temid0[W * H * 4];
    static uint8_t temid1[W * H * 4];
    int temaxdiff = 0;
    int teinform = 0;
    int tenp = 0;
    const float tes[3][3] = {
        { 0.0f, 0.0f, 0.0f },     // zero (the inertness point inside the grid)
        { 0.1f, 0.2f, 0.1f },     // mid
        { 2.0f, -1.0f, 0.5f }     // saturated R (>1 -> 255), negative G (-> 0), mid B
    };
    const float tms[2] = { 0.0f, 0.5f };
    const float trs[2] = { 1.0f, 0.5f };
    for (int ei = 0; ei < 3; ei++) {
        for (int li = 0; li < 2; li++) {
            const float *L = (li == 0) ? qL1 : qL2;
            for (int mi = 0; mi < 2; mi++) {
                float m = tms[mi], r = trs[mi];
                char tmsg[160];
                CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, m, r) == 0, "T1 set_material rc");
                CHECK(nh3d_set_material_emission_3d(tes[ei][0], tes[ei][1], tes[ei][2]) == 0, "T1 set_emission rc");
                snprintf(tmsg, sizeof(tmsg), "T1 draw rc E%d L%d m=%.1f r=%.1f", ei, li, m, r);
                CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, L, 0.0f, 1) == 0, tmsg);
                CHECK(nh_composite() == 0, "T1 composite");
                CHECK(nh_copy_pixels(qem, (size_t)(W * H * 4)) == 0, "T1 copy");
                if (li == 0 && mi == 0 && (ei == 0 || ei == 1)) {
                    if (ei == 0) memcpy(temid0, qem, sizeof(temid0));
                    else memcpy(temid1, qem, sizeof(temid1));
                }
                for (int pi = 0; pi < 2; pi++) {
                    int qx = qprx[pi], qy = qpry[pi];
                    float ndcx = 2.0f * ((float)qx + 0.5f) / 64.0f - 1.0f;
                    float ndcy = 1.0f - 2.0f * ((float)qy + 0.5f) / 64.0f;
                    float pxw = ndcx * 7.0f / qf;
                    float pyw = ndcy * 7.0f / qf;
                    float torc[3];
                    pbr_oracle(0.7f, 0.2f, 0.4f, 0, 0, 1, -pxw, -pyw, 7.0f,
                               L[0], L[1], L[2], L[0], L[1], L[2], m, r, torc);
                    // mat_shade_pbr:199 convention: the per-channel addition
                    // AFTER the kernel sum (the engine's own op order).
                    float expr = torc[0] + tes[ei][0];
                    float expg = torc[1] + tes[ei][1];
                    float expb = torc[2] + tes[ei][2];
                    int gi = (qy * 64 + qx) * 4;
                    int gr = qem[gi + 2], gg = qem[gi + 1], gb = qem[gi];
                    int wr = q_unorm_byte(expr), wg = q_unorm_byte(expg), wb = q_unorm_byte(expb);
                    int dr = abs(gr - wr), dg = abs(gg - wg), db = abs(gb - wb);
                    if (dr > temaxdiff) temaxdiff = dr;
                    if (dg > temaxdiff) temaxdiff = dg;
                    if (db > temaxdiff) temaxdiff = db;
                    snprintf(tmsg, sizeof(tmsg), "T1 parity E%d L%d m=%.1f r=%.1f probe(%d,%d) gpu=(%d,%d,%d) cpu=(%d,%d,%d)",
                             ei, li, m, r, qx, qy, gr, gg, gb, wr, wg, wb);
                    CHECK(dr <= 1 && dg <= 1 && db <= 1, tmsg);
                    if ((gr != 0 && gr != 255) || (gg != 0 && gg != 255) || (gb != 0 && gb != 255)) teinform++;
                    tenp++;
                    if (pi == 0 && mi == 0) {
                        printf("[hdcheck] T1 E%d L%d m=%.1f r=%.1f gpu=(%d,%d,%d) cpu=(%d,%d,%d)\n",
                               ei, li, m, r, gr, gg, gb, wr, wg, wb);
                    }
                }
            }
        }
    }
    CHECK(temaxdiff <= 1, "T1 grid max diff <= 1 UNORM");
    CHECK(teinform > 0, "T1 informative probes exist (non-vacuous parity)");
    printf("[hdcheck] T1 grid maxdiff=%d informative=%d/%d\n", temaxdiff, teinform, tenp);
    // Delta teeth: the mid-emission frame must differ from the zero-emission
    // frame by the emission delta at the primary probe (an inert emission term
    // would collapse the delta - the R110 silent-corruption lesson applied to
    // the full harness path). Expected deltas at (0.1,0.2,0.1): ~25/51/26 bytes.
    {
        int gi0 = (qpry[0] * 64 + qprx[0]) * 4;
        int drm = abs((int)temid1[gi0 + 2] - (int)temid0[gi0 + 2]);
        int dgm = abs((int)temid1[gi0 + 1] - (int)temid0[gi0 + 1]);
        int dbm = abs((int)temid1[gi0] - (int)temid0[gi0]);
        printf("[hdcheck] T1 delta teeth mid-vs-zero: dR=%d dG=%d dB=%d\n", drm, dgm, dbm);
        CHECK(drm >= 20 && dgm >= 45 && dbm >= 20, "T1 emission delta visible (term is LIVE, not inert)");
    }
    // T3 -------------------------------------------------------------------------
    // Refusals + domain witnesses. Capture the good frame first (the
    // post-refusal redraw target) with a known emission state.
    CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.5f, 0.5f) == 0, "T3 set material rc");
    CHECK(nh3d_set_material_emission_3d(0.1f, 0.2f, 0.1f) == 0, "T3 good emission rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "T3 good draw rc");
    CHECK(nh_composite() == 0, "T3 good composite");
    static uint8_t tqgood[W * H * 4];
    CHECK(nh_copy_pixels(tqgood, (size_t)(W * H * 4)) == 0, "T3 good copy");
    CHECK(nh3d_set_material_emission_3d(NAN, 0.0f, 0.0f) == 1, "T3 NaN er refused");
    CHECK(nh3d_set_material_emission_3d(0.0f, INFINITY, 0.0f) == 1, "T3 inf eg refused");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, -INFINITY) == 1, "T3 -inf eb refused");
    CHECK(nh3d_set_material_emission(NULL, 0.1f, 0.1f, 0.1f) == 1, "T3 NULL host core refused");
    // Out-of-domain FINITE values are ACCEPTED (the pass-through domain mirrors
    // the CPU's no-clamp contract - material.blood:199 adds verbatim; unlike
    // metallic/roughness there is NO shader clamp equivalence to pin here).
    CHECK(nh3d_set_material_emission_3d(-2.0f, 5.0f, 0.3f) == 0, "T3 out-of-domain finite accepted");
    // Behavioral no-mutation: restore the good emission explicitly and redraw -
    // the frame must be BYTE-IDENTICAL to the pre-refusal capture (a refusal
    // mutated nothing, and the knob stayed ON through the refusals).
    CHECK(nh3d_set_material_emission_3d(0.1f, 0.2f, 0.1f) == 0, "T3 restore emission rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "T3 redraw rc");
    CHECK(nh_composite() == 0, "T3 redraw composite");
    CHECK(nh_copy_pixels(qem, (size_t)(W * H * 4)) == 0, "T3 redraw copy");
    {
        int td3 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (tqgood[k] != qem[k]) td3++; }
        printf("[hdcheck] T3 refusal no-mutation framediff=%d\n", td3);
        CHECK(td3 == 0, "T3 refusals left the render byte-identical (no mutation)");
    }
    // T4 -------------------------------------------------------------------------
    // Neutrality (level a) + restore: knob OFF redraws BYTE-IDENTICAL to the
    // standing Q0 Lambert baseline (qbase).
    // Round-134 CONTRACT REFINEMENT (the Q9 note verbatim): the default lane
    // consumes the material state now, so the T3 section's leftover emission
    // (0.1, 0.2, 0.1 - T3's own no-mutation witness needs it) + the Q-section
    // albedo must be restored to DEFAULTS before the knob-off comparison. The
    // witness's intent is preserved under the refined contract.
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "T4 restore material defaults rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "T4 restore emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "T4 restore unlit off rc");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "T4 disable PBR rc");
    CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, qL2, 0.25f, 1) == 0, "T4 neutrality draw rc");
    CHECK(nh_composite() == 0, "T4 neutrality composite");
    static uint8_t tneu[W * H * 4];
    CHECK(nh_copy_pixels(tneu, (size_t)(W * H * 4)) == 0, "T4 neutrality copy");
    {
        int td4 = 0;
        for (int k = 0; k < W * H * 4; k++) { if (qbase[k] != tneu[k]) td4++; }
        printf("[hdcheck] T4 neutrality framediff=%d\n", td4);
        CHECK(td4 == 0, "T4 knob-off redraw BYTE-IDENTICAL to the standing Q0 baseline");
    }
    // Restore hygiene: emission zero + material defaults (the process ends here,
    // but the house convention keeps the terminal state clean).
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "T4 restore emission rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "T4 restore material rc");

    // U. Arc C: user-editable fragment shaders. Runs LAST (R101-R112
    // neutrality convention). The shader-authoring gap closed: a user-provided
    // FRAGMENT WGSL source runs through a dedicated pipeline variant of the
    // host mesh lane - the fixed C-side prelude supplies vs_mesh + the six-
    // binding table, the user's source supplies @fragment fn fs_user - with
    // the Phase-0-based fail-closed contract (the device error callback
    // captures naga/validation errors instead of aborting; the error-counter
    // gate fails the draw closed on any creation-window error because v29 may
    // return NON-NULL handles even on failure; failed handles are released +
    // never used - using one aborts at submit via Path B). Witnesses:
    // U0 hygiene + baseline; U1a constant-color oracle (EXACT integral bytes);
    // U1b normal-input reach (the R110 lesson applied to the user lane: the
    // vertex attribute must provably reach the fragment stage); U1c full-
    // binding-table access (shadow factor via bindings 3/4/5 on the all-lit
    // map); U2 invalid-shader fail-closed + no-mutation + LATCH (one
    // diagnostic per bad registration - the flood-bounding policy pinned via
    // the frozen error counter); U3 precedence (user > PBR - both knobs ON
    // renders the USER bytes, proven against a PBR-only frame); U4
    // determinism (double-run identity); U5 neutrality (knob-off redraw
    // byte-identical to the U0 baseline - the default module never recompiled);
    // U6 refusal battery + behavioral no-mutation (the last valid registration
    // survives every refusal). Source replacement + latch reset are witnessed
    // by U3's re-registration over U1c's source and U2's latch respectively.
    //
    // U0. state hygiene + baseline frame --------------------------------------
    float udL[3] = { 0.25f, 0.25f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(udL) == 0, "U0 set_light default rc (all-lit clear)");
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "U0 set_bias default rc");
    // Dedicated scene: the standing fronto-parallel quad (z=0 spanning
    // [-1.5,1.5]^2, normal +Z EXACTLY everywhere - the constant interpolant
    // makes the normal-debug oracle closed-form exact) under the Q witness
    // camera (qvp: E=(0,0,7) looking at the origin).
    static float uvw[4 * 8];
    static uint16_t uui[6];
    add_quad(uvw, uui, 0, 0, 0.0f, 1.5f, 4);
    const uint64_t uvvo[1] = { 0 }, uvn[1] = { 4 }, uivo[1] = { 0 }, uin[1] = { 6 };
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U0 baseline draw rc");
    CHECK(nh_composite() == 0, "U0 baseline composite");
    static uint8_t ubase[W * H * 4];
    CHECK(nh_copy_pixels(ubase, (size_t)(W * H * 4)) == 0, "U0 baseline copy");
    // Scene sanity: the center pixel carries quad content, not the clear color
    // (0.012,0.012,0.024 -> bytes (6,3,3) in BGRA order).
    CHECK(!(ubase[(32 * 64 + 32) * 4] == 6 && ubase[(32 * 64 + 32) * 4 + 1] == 3 && ubase[(32 * 64 + 32) * 4 + 2] == 3),
          "U0 baseline center is quad content");
    #define UPXC(buf, x, y, c) ((buf)[((size_t)(y) * W + (size_t)(x)) * 4 + (size_t)(c)])

    // U1a. CONSTANT-COLOR oracle: fs_user returns vec4f(0.2, 0.4, 1.0, 1.0)
    // -> BGRA bytes (B,G,R,A) = (255, 102, 51, 255) EXACTLY (0.2*255 = 51,
    // 0.4*255 = 102, 1.0*255 = 255 - all integral, no UNORM rounding
    // ambiguity). Proves the user fragment stage RUNS (the bytes differ from
    // every built-in variant's output for this scene).
    static const char uWgslConst[] =
        "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
        "    return vec4f(0.2, 0.4, 1.0, 1.0);\n"
        "}\n";
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslConst, strlen(uWgslConst)) == 0, "U1a set rc");
    CHECK(nh3d_use_user_shader_3d(1) == 0, "U1a enable rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U1a draw rc");
    CHECK(nh_composite() == 0, "U1a composite");
    static uint8_t ucon[W * H * 4];
    CHECK(nh_copy_pixels(ucon, (size_t)(W * H * 4)) == 0, "U1a copy");
    CHECK(UPXC(ucon, 32, 32, 0) == 255 && UPXC(ucon, 32, 32, 1) == 102 &&
          UPXC(ucon, 32, 32, 2) == 51 && UPXC(ucon, 32, 32, 3) == 255,
          "U1a constant-color oracle EXACT (255,102,51,255)");
    int udiff1 = 0;
    for (size_t k = 0; k < sizeof(ubase); k++) { if (ubase[k] != ucon[k]) udiff1++; }
    printf("[hdcheck] U1a user-vs-baseline framediff=%d\n", udiff1);
    CHECK(udiff1 > 0, "U1a user frame differs from baseline (additive, not inert)");

    // U1b. NORMAL-INPUT reach (the R110 vp[15] silent-corruption lesson
    // applied to the user lane): fs_user outputs vec4f(i.nrm, 1.0); the
    // quad's normal is EXACTLY (0,0,1) everywhere (fronto-parallel, constant
    // interpolant through the prelude's vs_mesh) -> BGRA (255,0,0,255). A
    // broken vertex-stage/interpolant path cannot produce this. The frame must
    // also DIFFER from U1a's constant frame (the normal channel is live, not
    // a stale read).
    static const char uWgslNrm[] =
        "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
        "    return vec4f(i.nrm, 1.0);\n"
        "}\n";
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslNrm, strlen(uWgslNrm)) == 0, "U1b set rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U1b draw rc");
    CHECK(nh_composite() == 0, "U1b composite");
    static uint8_t unrm[W * H * 4];
    CHECK(nh_copy_pixels(unrm, (size_t)(W * H * 4)) == 0, "U1b copy");
    CHECK(UPXC(unrm, 32, 32, 0) == 255 && UPXC(unrm, 32, 32, 1) == 0 &&
          UPXC(unrm, 32, 32, 2) == 0 && UPXC(unrm, 32, 32, 3) == 255,
          "U1b normal-input oracle EXACT (255,0,0,255)");
    int udiff1b = 0;
    for (size_t k = 0; k < sizeof(ucon); k++) { if (ucon[k] != unrm[k]) udiff1b++; }
    printf("[hdcheck] U1b normal-vs-constant framediff=%d\n", udiff1b);
    CHECK(udiff1b > 0, "U1b normal channel LIVE (frame differs from the constant shader)");

    // U1c. FULL-BINDING-TABLE access (the conventions table promises the user
    // shader can sample the shadow map + read BiasU): fs_user reads the shadow
    // factor at uv (0.5,0.5) via textureSampleCompare(shadow_tex, csamp, uv,
    // 1.0 - biasu.bias) and outputs it grayscale. The U0 all-lit clear makes
    // the stored depth exactly 1.0 and cref = 1.0 - 0.002 < 1.0 -> LIT ->
    // factor 1.0 -> bytes (255,255,255,255). A broken binding-3/4/5 path
    // cannot produce this (garbage read or validation failure).
    static const char uWgslSh[] =
        "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
        "    let sh = textureSampleCompare(shadow_tex, csamp, vec2f(0.5, 0.5), 1.0 - biasu.bias);\n"
        "    return vec4f(sh, sh, sh, 1.0);\n"
        "}\n";
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslSh, strlen(uWgslSh)) == 0, "U1c set rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U1c draw rc");
    CHECK(nh_composite() == 0, "U1c composite");
    static uint8_t ush[W * H * 4];
    CHECK(nh_copy_pixels(ush, (size_t)(W * H * 4)) == 0, "U1c copy");
    CHECK(UPXC(ush, 32, 32, 0) == 255 && UPXC(ush, 32, 32, 1) == 255 &&
          UPXC(ush, 32, 32, 2) == 255 && UPXC(ush, 32, 32, 3) == 255,
          "U1c shadow-access oracle EXACT (all-lit -> 255,255,255,255)");

    // U2. INVALID-SHADER behavior per the Phase-0 contract: registration is
    // CPU-side only (rc 0 - a syntactically invalid source REGISTERS), the
    // first enabled draw compiles lazily and FAILS CLOSED (rc 1) with the
    // captured diagnostic logged (the error counter proves the capture fired
    // instead of the historical abort), the scene target stays byte-identical
    // (element-wise no-mutation proof), and the LATCH holds (the second draw
    // refuses WITHOUT retrying the compile - the error counter must NOT
    // advance: one diagnostic per bad registration, the flood-bounding policy
    // pinned).
    static const char uWgslBad[] =
        "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
        "    return vec4f(1.0, 0.0, 0.0, 1.0)  // missing semicolon\n"
        "}\n";
    // Snapshot the scene BEFORE the attempt (the U1c user frame).
    static uint8_t ubefore[W * H * 4];
    CHECK(nh_composite() == 0, "U2 pre-snapshot composite");
    CHECK(nh_copy_pixels(ubefore, (size_t)(W * H * 4)) == 0, "U2 pre-snapshot copy");
    int ugen0 = nh3d_error_gen();
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslBad, strlen(uWgslBad)) == 0, "U2 invalid set rc (CPU-side accept)");
    int rc_bad = nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1);
    CHECK(rc_bad == 1, "U2 invalid shader draw FAILS CLOSED (rc 1)");
    CHECK(nh3d_error_gen() > ugen0, "U2 error counter advanced (diagnostic captured, process survived)");
    // No-mutation: the scene target still holds the pre-attempt frame.
    static uint8_t uaft[W * H * 4];
    CHECK(nh_composite() == 0, "U2 post composite");
    CHECK(nh_copy_pixels(uaft, (size_t)(W * H * 4)) == 0, "U2 post copy");
    int udiff2 = 0;
    for (size_t k = 0; k < sizeof(ubefore); k++) { if (ubefore[k] != uaft[k]) udiff2++; }
    printf("[hdcheck] U2 refusal no-mutation framediff=%d\n", udiff2);
    CHECK(udiff2 == 0, "U2 refused draw left the scene byte-identical (no mutation)");
    // LATCH: the second draw refuses WITHOUT a GPU retry (counter frozen).
    int ugen1 = nh3d_error_gen();
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 1,
          "U2 latched draw fails closed");
    CHECK(nh3d_error_gen() == ugen1, "U2 latch: no retry churn (counter frozen - one diagnostic per registration)");
    // Default lane untouched: disable + redraw == the U0 baseline.
    CHECK(nh3d_use_user_shader_3d(0) == 0, "U2 disable rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U2 default-lane draw rc");
    CHECK(nh_composite() == 0, "U2 default-lane composite");
    static uint8_t udflt[W * H * 4];
    CHECK(nh_copy_pixels(udflt, (size_t)(W * H * 4)) == 0, "U2 default-lane copy");
    int udiff2b = 0;
    for (size_t k = 0; k < sizeof(ubase); k++) { if (ubase[k] != udflt[k]) udiff2b++; }
    printf("[hdcheck] U2 default-lane-after-failure framediff=%d\n", udiff2b);
    CHECK(udiff2b == 0, "U2 default lane untouched by the failed user lane (byte-identical to U0 baseline)");

    // U3. PRECEDENCE (user > PBR > cascade > PCF > binary): with BOTH knobs
    // ON the user variant renders - the user fragment REPLACES the stage
    // entirely (documented decision). Re-register the constant-color shader
    // over U1c's source (witnesses source REPLACEMENT + the LATCH RESET on a
    // new registration), enable PBR with a distinctive material, draw -> the
    // USER bytes (not the PBR shade). The PBR-only frame (user OFF) proves the
    // two variants are distinguishable (the precedence assert has teeth).
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslConst, strlen(uWgslConst)) == 0, "U3 re-set rc (replacement + latch reset)");
    CHECK(nh3d_set_material_3d(0.9f, 0.1f, 0.1f, 1.0f, 0.1f) == 0, "U3 material rc");
    CHECK(nh3d_set_material_pbr_3d(1) == 0, "U3 PBR on rc");
    // PBR-only frame (user knob OFF): the contrast reference.
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U3 PBR-only draw rc");
    CHECK(nh_composite() == 0, "U3 PBR-only composite");
    static uint8_t upbr[W * H * 4];
    CHECK(nh_copy_pixels(upbr, (size_t)(W * H * 4)) == 0, "U3 PBR-only copy");
    // Both ON: the USER variant wins.
    CHECK(nh3d_use_user_shader_3d(1) == 0, "U3 enable user rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U3 both-on draw rc");
    CHECK(nh_composite() == 0, "U3 both-on composite");
    static uint8_t uboth[W * H * 4];
    CHECK(nh_copy_pixels(uboth, (size_t)(W * H * 4)) == 0, "U3 both-on copy");
    CHECK(UPXC(uboth, 32, 32, 0) == 255 && UPXC(uboth, 32, 32, 1) == 102 &&
          UPXC(uboth, 32, 32, 2) == 51 && UPXC(uboth, 32, 32, 3) == 255,
          "U3 precedence: user bytes win with PBR also ON (255,102,51,255)");
    int udiff3 = 0;
    for (size_t k = 0; k < sizeof(upbr); k++) { if (upbr[k] != uboth[k]) udiff3++; }
    printf("[hdcheck] U3 user-vs-PBR-only framediff=%d\n", udiff3);
    CHECK(udiff3 > 0, "U3 precedence frame differs from the PBR-only frame (teeth)");
    // Restore hygiene: PBR off + material defaults.
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "U3 PBR off rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "U3 material restore rc");

    // U4. DETERMINISM: the same user frame twice is byte-identical (no clock/
    // state drift in the lane; the double-run discipline).
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U4 run1 rc");
    CHECK(nh_composite() == 0, "U4 run1 composite");
    static uint8_t ud1[W * H * 4];
    CHECK(nh_copy_pixels(ud1, (size_t)(W * H * 4)) == 0, "U4 run1 copy");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U4 run2 rc");
    CHECK(nh_composite() == 0, "U4 run2 composite");
    static uint8_t ud2[W * H * 4];
    CHECK(nh_copy_pixels(ud2, (size_t)(W * H * 4)) == 0, "U4 run2 copy");
    int udiff4 = 0;
    for (size_t k = 0; k < sizeof(ud1); k++) { if (ud1[k] != ud2[k]) udiff4++; }
    printf("[hdcheck] U4 determinism framediff=%d\n", udiff4);
    CHECK(udiff4 == 0, "U4 double-run BYTE-IDENTICAL (determinism)");

    // U5. NEUTRALITY: knob OFF redraws BYTE-IDENTICAL to the U0 baseline (the
    // standing-baseline convention; the default shader module was never
    // recompiled - the round-103 variant-isolation precedent, pinned
    // empirically here).
    CHECK(nh3d_use_user_shader_3d(0) == 0, "U5 disable rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U5 neutrality draw rc");
    CHECK(nh_composite() == 0, "U5 neutrality composite");
    static uint8_t uneu[W * H * 4];
    CHECK(nh_copy_pixels(uneu, (size_t)(W * H * 4)) == 0, "U5 neutrality copy");
    int udiff5 = 0;
    for (size_t k = 0; k < sizeof(ubase); k++) { if (ubase[k] != uneu[k]) udiff5++; }
    printf("[hdcheck] U5 neutrality framediff=%d\n", udiff5);
    CHECK(udiff5 == 0, "U5 knob-off redraw BYTE-IDENTICAL to the U0 baseline");

    // U6. REFUSAL battery (fail-closed, no mutation): NULL src / empty /
    // over-cap / enabled outside {0,1} -> rc 1. Behavioral no-mutation: after
    // the refusals, re-enabling the LAST VALID registration (uWgslConst) draws
    // the user bytes - every refusal changed nothing.
    CHECK(nh3d_set_user_shader_3d(NULL, 10) == 1, "U6 NULL src refused");
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslConst, 0) == 1, "U6 empty src refused");
    static uint8_t ubig[NH3D_USER_SHADER_MAX_LOCAL + 1];
    memset(ubig, 'x', sizeof(ubig));
    memcpy(ubig, "fs_user", 7);   // the CAP is what refuses, not the content
    CHECK(nh3d_set_user_shader_3d(ubig, NH3D_USER_SHADER_MAX_LOCAL + 1) == 1, "U6 over-cap src refused");
    CHECK(nh3d_use_user_shader_3d(2) == 1, "U6 enabled=2 refused");
    CHECK(nh3d_use_user_shader_3d(-1) == 1, "U6 enabled=-1 refused");
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslConst, strlen(uWgslConst)) == 0, "U6 re-set valid rc");
    CHECK(nh3d_use_user_shader_3d(1) == 0, "U6 enable rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "U6 post-refusal draw rc");
    CHECK(nh_composite() == 0, "U6 post-refusal composite");
    static uint8_t uref[W * H * 4];
    CHECK(nh_copy_pixels(uref, (size_t)(W * H * 4)) == 0, "U6 post-refusal copy");
    int udiff6 = 0;
    for (size_t k = 0; k < sizeof(uboth); k++) { if (uboth[k] != uref[k]) udiff6++; }
    printf("[hdcheck] U6 refusal no-mutation framediff=%d\n", udiff6);
    CHECK(udiff6 == 0, "U6 refusals changed nothing (last valid registration intact)");
    // Terminal hygiene: knob off + no registered source dependency (the
    // registration itself is harmless CPU state; the knob goes OFF).
    CHECK(nh3d_use_user_shader_3d(0) == 0, "U6 disable rc");

    // V. Arc C MRT deepening: multiple render targets. Runs LAST (R101-R117
    // neutrality convention). The shader arc's documented gap item 3 closed:
    // ONE draw writes the scene color into target 0 AND an auxiliary debug
    // view into target 1 through a dedicated two-target pipeline variant -
    // with the R117 fail-closed contract inherited verbatim (counter-gated
    // creation windows + latch) and dual-readback oracle verification.
    // Witnesses:
    // V0 pre-lane refusal (readback BEFORE the first MRT draw -> 0: the aux
    // texture is NULL; sections A-U never enable MRT, so the lane is genuinely
    // not live here - the U2-precedent fail-closed form); V1 MRT-ON draw:
    // target 0 via composite == the U0 baseline BYTE-IDENTICAL (framediff=0 -
    // neutrality-within-MRT, the fs_mesh replication proven) + aux readback
    // center EXACT (255,0,0,255) [normal (0,0,1) -> vec4f(0,0,1,1) -> BGRA] +
    // cleared-background corner EXACT (0,0,0,255) + the error counter
    // UNCHANGED across the creation+draw window (clean-lane gate sanity);
    // V2 dual-readback independence (aux != scene, framediff>0 - teeth; aux
    // double-read identity); V3 precedence (user+PBR+MRT all ON -> MRT wins:
    // frame == baseline, differs from U3's user-wins frame - teeth); V4
    // determinism (double-run framediff=0 on BOTH targets); V5 neutrality
    // (knob-off redraw == baseline); V6 refusals (enabled outside {0,1} ->
    // rc 1; readback NULL/max=0 -> 0; behavioral no-mutation).
    //
    // V0. PRE-LANE refusal: the MRT lane is not live yet (no MRT-enabled draw
    // has run in this process), so the aux texture is NULL and the readback
    // must refuse closed with 0 (never garbage).
    static uint8_t vpre[W * H * 4];
    memset(vpre, 0xA5, sizeof(vpre));
    CHECK(nh3d_mrt_readback_3d(vpre, sizeof(vpre)) == 0, "V0 pre-lane readback refused (0)");

    // V1. MRT-ON draw: the lazy two-target creation happens HERE (gated). The
    // scene channel (target 0, via composite) must be BYTE-IDENTICAL to the
    // U0 baseline (the fs_mesh computation replicated verbatim), and the aux
    // target must carry the normal-debug content at the probed pixels. The
    // error counter must stay UNCHANGED across the whole window (the clean-
    // lane gate sanity: no Path-A error fires in normal operation).
    int vgen0 = nh3d_error_gen();
    CHECK(nh3d_use_mrt_3d(1) == 0, "V1 MRT enable rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "V1 MRT draw rc");
    CHECK(nh_composite() == 0, "V1 MRT composite");
    static uint8_t vmrt[W * H * 4];
    CHECK(nh_copy_pixels(vmrt, (size_t)(W * H * 4)) == 0, "V1 MRT copy");
    static uint8_t vaux[W * H * 4];
    CHECK(nh3d_mrt_readback_3d(vaux, sizeof(vaux)) == (int)sizeof(vaux), "V1 aux readback count");
    CHECK(nh3d_error_gen() == vgen0, "V1 error counter UNCHANGED (clean creation+draw - gate sanity)");
    // Neutrality-within-MRT: target 0 == the U0 baseline (element-wise).
    int vdiff1 = 0;
    for (size_t k = 0; k < sizeof(ubase); k++) { if (ubase[k] != vmrt[k]) vdiff1++; }
    printf("[hdcheck] V1 neutrality framediff=%d\n", vdiff1);
    CHECK(vdiff1 == 0, "V1 target 0 BYTE-IDENTICAL to the U0 baseline (neutrality-within-MRT)");
    // Aux center: the quad's normal is EXACTLY (0,0,1) everywhere (constant
    // interpolant) -> vec4f(0,0,1,1) -> BGRA (255,0,0,255) EXACTLY.
    CHECK(UPXC(vaux, 32, 32, 0) == 255 && UPXC(vaux, 32, 32, 1) == 0 &&
          UPXC(vaux, 32, 32, 2) == 0 && UPXC(vaux, 32, 32, 3) == 255,
          "V1 aux center normal-debug oracle EXACT (255,0,0,255)");
    // Cleared background: the corner (outside the quad) reads the aux clear
    // value (0,0,0,1) -> BGRA (0,0,0,255) EXACTLY.
    CHECK(UPXC(vaux, 2, 2, 0) == 0 && UPXC(vaux, 2, 2, 1) == 0 &&
          UPXC(vaux, 2, 2, 2) == 0 && UPXC(vaux, 2, 2, 3) == 255,
          "V1 aux cleared-background oracle EXACT (0,0,0,255)");

    // V2. DUAL-READBACK INDEPENDENCE: the aux frame must DIFFER from the
    // scene frame (the aux is a distinct texture, not an alias of the scene
    // target - THE TEETH: an aliased readback would make every aux oracle
    // vacuous), and the aux double-read must be identity (readback stability).
    int vdiff2 = 0;
    for (size_t k = 0; k < sizeof(ubase); k++) { if (ubase[k] != vaux[k]) vdiff2++; }
    printf("[hdcheck] V2 aux-vs-scene framediff=%d\n", vdiff2);
    CHECK(vdiff2 > 0, "V2 aux frame differs from the scene frame (distinct texture - teeth)");
    static uint8_t vaux2[W * H * 4];
    CHECK(nh3d_mrt_readback_3d(vaux2, sizeof(vaux2)) == (int)sizeof(vaux2), "V2 aux re-read count");
    int vdiff2b = 0;
    for (size_t k = 0; k < sizeof(vaux); k++) { if (vaux[k] != vaux2[k]) vdiff2b++; }
    printf("[hdcheck] V2 aux double-read framediff=%d\n", vdiff2b);
    CHECK(vdiff2b == 0, "V2 aux double-read BYTE-IDENTICAL (readback stability)");

    // V3. PRECEDENCE (MRT > USER > PBR > cascade > PCF > binary): with the
    // USER knob ON (the constant shader re-registered over U1c's source) and
    // PBR ON (distinctive material), the MRT variant STILL WINS - the frame
    // stays byte-identical to the U0 baseline and DIFFERS from U3's user-wins
    // frame (THE TEETH: the precedence assert has a distinguishable contrast
    // reference). The aux keeps the normal-debug content (the user constant
    // color appears nowhere).
    CHECK(nh3d_set_user_shader_3d((const uint8_t *)uWgslConst, strlen(uWgslConst)) == 0, "V3 user re-set rc");
    CHECK(nh3d_use_user_shader_3d(1) == 0, "V3 user enable rc");
    CHECK(nh3d_set_material_3d(0.9f, 0.1f, 0.1f, 1.0f, 0.1f) == 0, "V3 material rc");
    CHECK(nh3d_set_material_pbr_3d(1) == 0, "V3 PBR on rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "V3 precedence draw rc");
    CHECK(nh_composite() == 0, "V3 precedence composite");
    static uint8_t vprec[W * H * 4];
    CHECK(nh_copy_pixels(vprec, (size_t)(W * H * 4)) == 0, "V3 precedence copy");
    static uint8_t vaux3[W * H * 4];
    CHECK(nh3d_mrt_readback_3d(vaux3, sizeof(vaux3)) == (int)sizeof(vaux3), "V3 aux readback count");
    int vdiff3 = 0;
    for (size_t k = 0; k < sizeof(ubase); k++) { if (ubase[k] != vprec[k]) vdiff3++; }
    printf("[hdcheck] V3 precedence-vs-baseline framediff=%d\n", vdiff3);
    CHECK(vdiff3 == 0, "V3 MRT wins with user+PBR also ON (frame == baseline)");
    int vdiff3b = 0;
    for (size_t k = 0; k < sizeof(uboth); k++) { if (uboth[k] != vprec[k]) vdiff3b++; }
    printf("[hdcheck] V3 precedence-vs-user-wins framediff=%d\n", vdiff3b);
    CHECK(vdiff3b > 0, "V3 precedence frame differs from U3's user-wins frame (teeth)");
    // The user constant color (BGRA 255,102,51,255) must NOT appear at the
    // center of the aux target (the user stage was bypassed entirely).
    CHECK(!(UPXC(vaux3, 32, 32, 0) == 255 && UPXC(vaux3, 32, 32, 1) == 102 &&
            UPXC(vaux3, 32, 32, 2) == 51),
          "V3 user bytes absent from the aux target (MRT stage bypassed the user lane)");
    // Restore hygiene: user off + PBR off + material defaults.
    CHECK(nh3d_use_user_shader_3d(0) == 0, "V3 user disable rc");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "V3 PBR off rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "V3 material restore rc");

    // V4. DETERMINISM: the same MRT frame twice is byte-identical on BOTH
    // targets (no clock/state drift in the lane; the double-run discipline).
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "V4 run1 rc");
    CHECK(nh_composite() == 0, "V4 run1 composite");
    static uint8_t vd1[W * H * 4];
    CHECK(nh_copy_pixels(vd1, (size_t)(W * H * 4)) == 0, "V4 run1 copy");
    static uint8_t vauxd[W * H * 4];
    CHECK(nh3d_mrt_readback_3d(vauxd, sizeof(vauxd)) == (int)sizeof(vauxd), "V4 aux readback count");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "V4 run2 rc");
    CHECK(nh_composite() == 0, "V4 run2 composite");
    static uint8_t vd2[W * H * 4];
    CHECK(nh_copy_pixels(vd2, (size_t)(W * H * 4)) == 0, "V4 run2 copy");
    static uint8_t vauxd2[W * H * 4];
    CHECK(nh3d_mrt_readback_3d(vauxd2, sizeof(vauxd2)) == (int)sizeof(vauxd2), "V4 aux readback count 2");
    int vdiff4 = 0, vdiff4b = 0;
    for (size_t k = 0; k < sizeof(vd1); k++) { if (vd1[k] != vd2[k]) vdiff4++; if (vauxd[k] != vauxd2[k]) vdiff4b++; }
    printf("[hdcheck] V4 determinism scene framediff=%d aux framediff=%d\n", vdiff4, vdiff4b);
    CHECK(vdiff4 == 0 && vdiff4b == 0, "V4 double-run BYTE-IDENTICAL on BOTH targets (determinism)");

    // V5. NEUTRALITY: knob OFF redraws BYTE-IDENTICAL to the U0 baseline (the
    // standing-baseline convention; the MRT variant exists but the default
    // path is untouched - the round-103 variant-isolation precedent, pinned
    // empirically here AFTER the MRT lane has been exercised).
    CHECK(nh3d_use_mrt_3d(0) == 0, "V5 MRT disable rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "V5 neutrality draw rc");
    CHECK(nh_composite() == 0, "V5 neutrality composite");
    static uint8_t vneu[W * H * 4];
    CHECK(nh_copy_pixels(vneu, (size_t)(W * H * 4)) == 0, "V5 neutrality copy");
    int vdiff5 = 0;
    for (size_t k = 0; k < sizeof(ubase); k++) { if (ubase[k] != vneu[k]) vdiff5++; }
    printf("[hdcheck] V5 neutrality framediff=%d\n", vdiff5);
    CHECK(vdiff5 == 0, "V5 knob-off redraw BYTE-IDENTICAL to the U0 baseline");

    // V6. REFUSAL battery (fail-closed, no mutation): enabled outside {0,1}
    // -> rc 1; readback NULL out / max_bytes=0 -> 0. Behavioral no-mutation:
    // after the refusals, re-enabling the MRT knob draws the oracle frame
    // again (every refusal changed nothing).
    CHECK(nh3d_use_mrt_3d(2) == 1, "V6 enabled=2 refused");
    CHECK(nh3d_use_mrt_3d(-1) == 1, "V6 enabled=-1 refused");
    CHECK(nh3d_mrt_readback_3d(NULL, 10) == 0, "V6 readback NULL out refused");
    CHECK(nh3d_mrt_readback_3d(vpre, 0) == 0, "V6 readback max=0 refused");
    CHECK(nh3d_use_mrt_3d(1) == 0, "V6 re-enable rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "V6 post-refusal draw rc");
    CHECK(nh_composite() == 0, "V6 post-refusal composite");
    static uint8_t vref[W * H * 4];
    CHECK(nh_copy_pixels(vref, (size_t)(W * H * 4)) == 0, "V6 post-refusal copy");
    static uint8_t vauxr[W * H * 4];
    CHECK(nh3d_mrt_readback_3d(vauxr, sizeof(vauxr)) == (int)sizeof(vauxr), "V6 aux readback count");
    int vdiff6 = 0, vdiff6b = 0;
    for (size_t k = 0; k < sizeof(vd1); k++) { if (vd1[k] != vref[k]) vdiff6++; if (vauxd[k] != vauxr[k]) vdiff6b++; }
    printf("[hdcheck] V6 refusal no-mutation scene framediff=%d aux framediff=%d\n", vdiff6, vdiff6b);
    CHECK(vdiff6 == 0 && vdiff6b == 0, "V6 refusals changed nothing (both targets intact)");
    // Terminal hygiene: the MRT knob goes OFF (the lane's resources are
    // harmless module state; the knob goes OFF like every other lane).
    CHECK(nh3d_use_mrt_3d(0) == 0, "V6 MRT disable rc");

    // W. Arc C compute deepening: GPU compute pipelines. Runs LAST (R101-R117
    // neutrality convention). The shader arc's documented gap item 4 closed:
    // the engine's FIRST GPU-COMPUTE lane - a fixed per-element transform kernel
    // (out[i] = in[i]*2+1) runs through ONE compute dispatch and reads back
    // through a dedicated CopyDst|MapRead staging buffer - with the R117
    // fail-closed contract inherited verbatim (counter-gated creation windows +
    // latch) and readback-oracle verification. The lane is INDEPENDENT of the
    // render resources (device+queue only - no cap bit), which W5 pins empirically.
    // Witnesses:
    // W0 hygiene (error-counter baseline; the render lanes are untouched by the
    // compute section's arrival). W1 first compute (the lazy gated creation
    // happens HERE): the oracle is EXACT element-wise (out[i] == 2*in[i]+1 for
    // every i; n=200 is NOT a workgroup multiple -> the count guard is exercised)
    // AND the error counter is UNCHANGED across the whole creation+dispatch
    // window (the clean-lane gate sanity - no Path-A error fires in normal
    // operation). W2 determinism (double-run byte-identity). W3 distinct input
    // -> distinct output + its own closed-form oracle (the kernel computes, it
    // does not copy - teeth). W4 refusal battery (NULL host/in/out, n=0, n>cap
    // -> rc 1 with the counter unchanged). W5 NEUTRALITY: render frame A, run
    // compute twice, render frame B - A == B BYTE-IDENTICAL (compute leaves the
    // render lane untouched; the render lane's own determinism was pinned by V4,
    // so a divergence here indicts the compute lane). W6 terminal hygiene.
    //
    // W0. hygiene: snapshot the error counter (the compute creation windows must
    // leave it untouched on the clean path) and confirm the render lane is live
    // (the U0 baseline frame exists from section U).
    int wgen0 = nh3d_error_gen();
    enum { WN = 200 };   // not a workgroup multiple (64): ceil(200/64)=4 workgroups
    static float win[WN], wout[WN], wout2[WN], win3[WN], wout3[WN];
    for (int i = 0; i < WN; i++) win[i] = (float)i;   // in[i]=i -> out[i]=2i+1

    // W1. first compute: the lazy gated creation (module/pipeline/buffers/bind
    // group) happens inside this call. The oracle must be EXACT and the counter
    // must stay clean (the gate sanity: a dirty creation window would fire the
    // device callback + move the counter).
    CHECK(nh3d_compute_transform_3d(win, WN, wout) == 0, "W1 compute rc");
    CHECK(nh3d_error_gen() == wgen0, "W1 error counter UNCHANGED (clean creation+dispatch - gate sanity)");
    int wof = 0;
    for (int i = 0; i < WN; i++) { float exp = win[i] * 2.0f + 1.0f; if (wout[i] != exp) wof++; }
    printf("[hdcheck] W1 oracle mismatches=%d\n", wof);
    CHECK(wof == 0, "W1 oracle EXACT (out[i] == 2*in[i]+1 element-wise)");
    // Probe witnesses (greppable exact values): out[0]=1, out[1]=3, out[199]=399.
    CHECK(wout[0] == 1.0f && wout[1] == 3.0f && wout[WN - 1] == 399.0f, "W1 probe oracles EXACT (1/3/399)");

    // W2. determinism: the same dispatch twice is byte-identical (no clock/state
    // drift in the lane; the double-run discipline).
    CHECK(nh3d_compute_transform_3d(win, WN, wout2) == 0, "W2 run2 rc");
    int wdf = 0;
    for (int i = 0; i < WN; i++) { if (wout[i] != wout2[i]) wdf++; }
    printf("[hdcheck] W2 determinism diff=%d\n", wdf);
    CHECK(wdf == 0, "W2 double-run BYTE-IDENTICAL (determinism)");

    // W3. distinct input -> distinct output + its own closed-form oracle (THE
    // TEETH: a kernel that copied its input, or ignored the count uniform, would
    // fail both the changed-count AND the distinct-oracle asserts). in3[i]=3i+1
    // -> out3[i]=6i+3 (every element differs from run1's 2i+1).
    for (int i = 0; i < WN; i++) win3[i] = 3.0f * (float)i + 1.0f;
    CHECK(nh3d_compute_transform_3d(win3, WN, wout3) == 0, "W3 distinct rc");
    int wch = 0, wdm = 0;
    for (int i = 0; i < WN; i++) {
        if (wout3[i] != wout[i]) wch++;
        float exp = win3[i] * 2.0f + 1.0f;
        if (wout3[i] != exp) wdm++;
    }
    printf("[hdcheck] W3 distinct changed=%d oracle mismatches=%d\n", wch, wdm);
    CHECK(wch == WN, "W3 every element differs from run1 (kernel computes - teeth)");
    CHECK(wdm == 0, "W3 distinct oracle EXACT (out3[i] == 2*in3[i]+1)");

    // W4. refusal battery (fail-closed, no GPU work, no counter movement):
    // NULL host (core), NULL in, NULL out, n=0, n>cap -> rc 1. The n>cap case
    // passes the WN-sized `win` buffer: the core refuses on the COUNT before any
    // read, so no out-of-bounds access occurs.
    int wgenR = nh3d_error_gen();
    CHECK(nh3d_compute_transform(NULL, win, WN, wout) == 1, "W4 NULL host refused (core)");
    CHECK(nh3d_compute_transform_3d(NULL, WN, wout) == 1, "W4 NULL in refused");
    CHECK(nh3d_compute_transform_3d(win, WN, NULL) == 1, "W4 NULL out refused");
    CHECK(nh3d_compute_transform_3d(win, 0, wout) == 1, "W4 n=0 refused");
    CHECK(nh3d_compute_transform_3d(win, NH3D_COMPUTE_MAX_ELEMS_LOCAL + 1u, wout) == 1, "W4 n>cap refused");
    CHECK(nh3d_error_gen() == wgenR, "W4 refusals left the counter unchanged");

    // W5. NEUTRALITY: render the standing quad scene (frame A), run compute twice
    // (exercising the lane between the renders), render the SAME scene again
    // (frame B) - A must be BYTE-IDENTICAL to B (compute leaves the render lane
    // untouched). The render lane's own determinism was pinned by V4, so a
    // divergence here indicts the compute lane specifically.
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "W5 frameA draw rc");
    CHECK(nh_composite() == 0, "W5 frameA composite");
    static uint8_t wfrA[W * H * 4];
    CHECK(nh_copy_pixels(wfrA, (size_t)(W * H * 4)) == 0, "W5 frameA copy");
    // Non-vacuity: frame A's center must carry quad content, not the clear color
    // (0.012,0.012,0.024 -> BGRA bytes (6,3,3)) - an all-clear frame would make
    // the A==B neutrality assert vacuous (the U0 sanity-check discipline).
    CHECK(!(UPXC(wfrA, 32, 32, 0) == 6 && UPXC(wfrA, 32, 32, 1) == 3 && UPXC(wfrA, 32, 32, 2) == 3),
          "W5 frameA center is quad content (non-vacuity)");
    CHECK(nh3d_compute_transform_3d(win, WN, wout) == 0, "W5 compute1 rc");
    CHECK(nh3d_compute_transform_3d(win3, WN, wout3) == 0, "W5 compute2 rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "W5 frameB draw rc");
    CHECK(nh_composite() == 0, "W5 frameB composite");
    static uint8_t wfrB[W * H * 4];
    CHECK(nh_copy_pixels(wfrB, (size_t)(W * H * 4)) == 0, "W5 frameB copy");
    int wnd = 0;
    for (size_t k = 0; k < sizeof(wfrA); k++) { if (wfrA[k] != wfrB[k]) wnd++; }
    printf("[hdcheck] W5 neutrality framediff=%d\n", wnd);
    CHECK(wnd == 0, "W5 render lane BYTE-IDENTICAL across compute (neutrality)");

    // W6. terminal hygiene: the final error-counter snapshot must still equal the
    // W0 baseline (the WHOLE compute section - creation + every dispatch + every
    // refusal - fired ZERO Path-A errors on the clean path).
    CHECK(nh3d_error_gen() == wgen0, "W6 error counter STILL at the W0 baseline (whole-section gate sanity)");

    // X. Arc C compute+render interop (deepening part 2). Runs LAST (R101-R117
    // neutrality convention). The compute arc's gap-list items 1+3 opened: the
    // R126 compute lane's output CONSUMED by the render lane - the FIXED
    // transform kernel's results bridged into a module-owned BGRA8Unorm
    // modulation texture via CopyBufferToTexture and sampled by a dedicated
    // full-screen render pipeline into the scene target, witnessed byte-for-
    // byte by the pixel oracle (the P0 probe proved the UNORM round-trip exact
    // on this stack, so NO tolerance is needed). The storage-texture direct
    // path was REJECTED by naga v29 (all three WGSL forms failed at module
    // creation - render3d_common.h's interop section records the probe matrix);
    // the buffer -> copy -> texture bridge is the shipped architecture.
    // Witnesses:
    // X0 hygiene (error-counter baseline; gi passthrough re-asserted).
    // X1 PRE-LANE refusals (U2 precedent): the view render BEFORE any bridge
    //    call refuses closed (rc 1, counter unchanged) - it never samples
    //    undefined content; plus the NULL-host and clear_first-out-of-domain
    //    forms.
    // X2 first interop (the lazy gated creations happen HERE - the modulation
    //    texture + the view lane): n = NH3D_COMPUTE_MAX_ELEMS (full texture
    //    coverage -> every pixel deterministic); the FULL-FRAME oracle is
    //    element-wise EXACT (pixel (px,py) <-> texel (4px+2, 4py+2) <->
    //    out[ti]=2*ti+1's LE f32 bits as BGRA bytes, A=255 forced - the
    //    orientation convention the vertex stage's v-flip makes direct) + probe
    //    witnesses + non-vacuity + the counter UNCHANGED across creation +
    //    dispatch + copy (the gate sanity).
    // X3 determinism (double-run byte-identity, framediff=0).
    // X4 distinct input -> distinct frame + its own closed-form oracle (the
    //    kernel computes, it does not copy - teeth; every pixel differs).
    // X5 MULTIPLE DISPATCHES PER FRAME (gap item 1 at entry level): TWO bridge
    //    calls in ONE frame (win3big then winbig), ONE view render - the LATER
    //    dispatch's content wins via queue ordering (frame == winbig oracle,
    //    framediff vs X4 == W*H).
    // X6 PARTIAL-UPDATE CONTAINMENT (the copy-geometry teeth): n=1540 (rows_full
    //    = 6 + rem = 4 - the TWO-BOX copy path with a PIXEL-VISIBLE remainder)
    //    rewrites texels [0,1540) only: changed=65 / unchanged=4031 pinned
    //    element-wise (a wrong row count OR a missing remainder box fires the
    //    oracle).
    // X7 refusal battery (NULL host/in, n=0, n>cap -> rc 1, counter unchanged).
    // X8 NEUTRALITY (the W5 shape): mesh frame A, interop ops, mesh frame B -
    //    A == B BYTE-IDENTICAL (the interop lane leaves the render lane
    //    untouched).
    // X9 terminal hygiene (the counter still at the X0 baseline).
    //
    // X0. hygiene: snapshot the error counter (the interop creation windows must
    // leave it untouched on the clean path) and re-assert the gi passthrough
    // (fs_comp: scene*(gi_amb+light_intensity) + light_rgb; gi=1 + the black
    // light target the bridge entry's clear establishes = pure passthrough).
    int xgen0 = nh3d_error_gen();
    nh_set_gi(1.0f);
    enum { XN_BIG = NH3D_COMPUTE_MAX_ELEMS_LOCAL, XN_SMALL = 1540 };
    static float winbig[XN_BIG], win3big[XN_BIG], wsmall[XN_SMALL];
    for (int i = 0; i < XN_BIG; i++) { winbig[i] = (float)i; win3big[i] = 3.0f * (float)i + 1.0f; }
    for (int i = 0; i < XN_SMALL; i++) wsmall[i] = (float)i + 1000.0f;

    // X1. PRE-LANE refusals (the U2-precedent fail-closed form): the view render
    // before ANY bridge call refuses closed (the modulation texture is NULL -
    // the lane is not live); it must NEVER sample undefined content. Plus the
    // NULL-host and clear_first-out-of-domain forms. The counter stays put.
    int xgen1 = nh3d_error_gen();
    CHECK(nh3d_compute_view_render_3d(1) == 1, "X1 view render pre-lane refused (U2 form)");
    CHECK(nh3d_compute_view_render(NULL, 1) == 1, "X1 NULL host refused (core)");
    CHECK(nh3d_compute_view_render_3d(2) == 1, "X1 clear_first=2 refused");
    CHECK(nh3d_compute_view_render_3d(-1) == 1, "X1 clear_first=-1 refused");
    CHECK(nh3d_error_gen() == xgen1, "X1 refusals left the counter unchanged");

    // X2. first interop: the lazy gated creations (modulation texture + view
    // lane) happen inside this bridge call + the view render. The oracle is
    // EXACT on EVERY pixel (no tolerance - the probe's round-trip verdict).
    CHECK(nh3d_compute_to_texture_3d(winbig, XN_BIG) == 0, "X2 bridge rc");
    CHECK(nh3d_error_gen() == xgen1, "X2 bridge error counter UNCHANGED (clean creation+dispatch+copy - gate sanity)");
    CHECK(nh3d_compute_view_render_3d(1) == 0, "X2 view render rc");
    CHECK(nh_composite() == 0, "X2 composite");
    static uint8_t xfr[W * H * 4];
    CHECK(nh_copy_pixels(xfr, (size_t)(W * H * 4)) == 0, "X2 copy");
    int xof = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            // Orientation convention (probe-discovered, v-flipped in the vertex
            // stage): pixel (px,py) <-> texel (floor((px+0.5)*256/W), floor((py+0.5)*256/H))
            // = (4px+2, 4py+2) at W=H=64; index i = ty*256+tx; out[i]=2i+1.
            int tx = ((2 * px + 1) * 256) / (2 * W);   // floor((px+0.5)*256/W) exact-int (= 4px+2 at W=64)
            int ty = ((2 * py + 1) * 256) / (2 * H);
            uint64_t ti = (uint64_t)ty * 256u + (uint64_t)tx;
            float ov = 2.0f * (float)ti + 1.0f;
            uint32_t bits; memcpy(&bits, &ov, 4);
            const uint8_t *p = xfr + ((size_t)py * W + px) * 4;
            if (p[0] != (uint8_t)(bits & 255u)) xof++;
            else if (p[1] != (uint8_t)((bits >> 8) & 255u)) xof++;
            else if (p[2] != (uint8_t)((bits >> 16) & 255u)) xof++;
            else if (p[3] != 255u) xof++;
        }
    }
    printf("[hdcheck] X2 oracle mismatches=%d\n", xof);
    CHECK(xof == 0, "X2 full-frame oracle EXACT (compute output reaches the render side byte-for-byte)");
    // Probe witnesses (greppable exact values; the bytes are the LE f32 bits of
    // 2*ti+1 as BGRA, A forced 255): (0,0) ti=514 -> 1029.0; (32,32) ti=33410
    // -> 66821.0; (63,63) ti=65278 -> 130557.0.
    printf("[hdcheck] X2 probes (0,0)=(%d,%d,%d,%d) (32,32)=(%d,%d,%d,%d) (63,63)=(%d,%d,%d,%d)\n",
           UPXC(xfr, 0, 0, 0), UPXC(xfr, 0, 0, 1), UPXC(xfr, 0, 0, 2), UPXC(xfr, 0, 0, 3),
           UPXC(xfr, 32, 32, 0), UPXC(xfr, 32, 32, 1), UPXC(xfr, 32, 32, 2), UPXC(xfr, 32, 32, 3),
           UPXC(xfr, 63, 63, 0), UPXC(xfr, 63, 63, 1), UPXC(xfr, 63, 63, 2), UPXC(xfr, 63, 63, 3));
    CHECK(UPXC(xfr, 0, 0, 0) == 0 && UPXC(xfr, 0, 0, 1) == 160 && UPXC(xfr, 0, 0, 2) == 128 && UPXC(xfr, 0, 0, 3) == 255,
          "X2 probe (0,0) EXACT (0,160,128,255)");
    CHECK(UPXC(xfr, 32, 32, 0) == 128 && UPXC(xfr, 32, 32, 1) == 130 && UPXC(xfr, 32, 32, 2) == 130 && UPXC(xfr, 32, 32, 3) == 255,
          "X2 probe (32,32) EXACT (128,130,130,255)");
    CHECK(UPXC(xfr, 63, 63, 0) == 128 && UPXC(xfr, 63, 63, 1) == 254 && UPXC(xfr, 63, 63, 2) == 254 && UPXC(xfr, 63, 63, 3) == 255,
          "X2 probe (63,63) EXACT (128,254,254,255)");
    // Non-vacuity: the center must carry compute-view content, NOT the clear
    // color (0.012,0.012,0.024 -> BGRA bytes (6,3,3)) - an all-clear frame would
    // make the oracle vacuous (the W5 sanity-check discipline).
    CHECK(!(UPXC(xfr, 32, 32, 0) == 6 && UPXC(xfr, 32, 32, 1) == 3 && UPXC(xfr, 32, 32, 2) == 3),
          "X2 frame center is compute-view content (non-vacuity)");

    // X3. determinism: the same bridge + render twice is BYTE-IDENTICAL (no
    // clock/state drift in the lane; the double-run discipline).
    CHECK(nh3d_compute_to_texture_3d(winbig, XN_BIG) == 0, "X3 bridge2 rc");
    CHECK(nh3d_compute_view_render_3d(1) == 0, "X3 view render2 rc");
    CHECK(nh_composite() == 0, "X3 composite2");
    static uint8_t xfr2[W * H * 4];
    CHECK(nh_copy_pixels(xfr2, (size_t)(W * H * 4)) == 0, "X3 copy2");
    int xdf = 0;
    for (size_t k = 0; k < sizeof(xfr); k++) { if (xfr[k] != xfr2[k]) xdf++; }
    printf("[hdcheck] X3 determinism framediff=%d\n", xdf);
    CHECK(xdf == 0, "X3 double-run BYTE-IDENTICAL (determinism)");

    // X4. distinct input -> distinct frame + its own closed-form oracle (THE
    // TEETH: a bridge that copied stale texture content, or a kernel that did
    // not compute, would fail both the changed-count AND the distinct-oracle
    // asserts). in3[i]=3i+1 -> out3[i]=6i+3 (every probed value differs from
    // X2's 2i+1).
    CHECK(nh3d_compute_to_texture_3d(win3big, XN_BIG) == 0, "X4 distinct bridge rc");
    CHECK(nh3d_compute_view_render_3d(1) == 0, "X4 distinct view render rc");
    CHECK(nh_composite() == 0, "X4 distinct composite");
    static uint8_t xfr3[W * H * 4];
    CHECK(nh_copy_pixels(xfr3, (size_t)(W * H * 4)) == 0, "X4 distinct copy");
    int xch = 0, xdm = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            int tx = ((2 * px + 1) * 256) / (2 * W);   // floor((px+0.5)*256/W) exact-int
            int ty = ((2 * py + 1) * 256) / (2 * H);
            uint64_t ti = (uint64_t)ty * 256u + (uint64_t)tx;
            float ov = 6.0f * (float)ti + 3.0f;
            uint32_t bits; memcpy(&bits, &ov, 4);
            const uint8_t *p = xfr3 + ((size_t)py * W + px) * 4;
            const uint8_t *q = xfr + ((size_t)py * W + px) * 4;
            if (p[0] != q[0] || p[1] != q[1] || p[2] != q[2] || p[3] != q[3]) xch++;
            if (p[0] != (uint8_t)(bits & 255u)) xdm++;
            else if (p[1] != (uint8_t)((bits >> 8) & 255u)) xdm++;
            else if (p[2] != (uint8_t)((bits >> 16) & 255u)) xdm++;
            else if (p[3] != 255u) xdm++;
        }
    }
    printf("[hdcheck] X4 distinct changed=%d oracle mismatches=%d\n", xch, xdm);
    CHECK(xch == W * H, "X4 every pixel differs from X2 (kernel computes - teeth)");
    CHECK(xdm == 0, "X4 distinct oracle EXACT (out3[i] == 6*ti+3)");
    // Probe witnesses (greppable): (0,0) -> 3.0 = (0,240,64,255); (32,32) ->
    // 200463.0 = (192,195,67,255); (63,63) -> 391671.0 = (224,62,191,255).
    CHECK(UPXC(xfr3, 0, 0, 0) == 0 && UPXC(xfr3, 0, 0, 1) == 240 && UPXC(xfr3, 0, 0, 2) == 64,
          "X4 probe (0,0) EXACT (0,240,64)");
    CHECK(UPXC(xfr3, 32, 32, 0) == 192 && UPXC(xfr3, 32, 32, 1) == 195 && UPXC(xfr3, 32, 32, 2) == 67,
          "X4 probe (32,32) EXACT (192,195,67)");
    CHECK(UPXC(xfr3, 63, 63, 0) == 224 && UPXC(xfr3, 63, 63, 1) == 62 && UPXC(xfr3, 63, 63, 2) == 191,
          "X4 probe (63,63) EXACT (224,62,191)");

    // X5. MULTIPLE DISPATCHES PER FRAME (gap item 1 at entry level): TWO bridge
    // calls in ONE frame (win3big then winbig), ONE view render - the LATER
    // dispatch's content wins via queue ordering (the probe's cross-submit
    // verdict at entry level). The frame must equal the winbig oracle (mismatches
    // 0) AND differ from X4's frame on EVERY pixel (the later dispatch fully
    // replaced the earlier one's content).
    CHECK(nh3d_compute_to_texture_3d(win3big, XN_BIG) == 0, "X5 dispatch1 rc");
    CHECK(nh3d_compute_to_texture_3d(winbig, XN_BIG) == 0, "X5 dispatch2 rc");
    CHECK(nh3d_compute_view_render_3d(1) == 0, "X5 view render rc");
    CHECK(nh_composite() == 0, "X5 composite");
    static uint8_t xfr4[W * H * 4];
    CHECK(nh_copy_pixels(xfr4, (size_t)(W * H * 4)) == 0, "X5 copy");
    int xmd = 0, xmw = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            int tx = ((2 * px + 1) * 256) / (2 * W);   // floor((px+0.5)*256/W) exact-int
            int ty = ((2 * py + 1) * 256) / (2 * H);
            uint64_t ti = (uint64_t)ty * 256u + (uint64_t)tx;
            float ov = 2.0f * (float)ti + 1.0f;
            uint32_t bits; memcpy(&bits, &ov, 4);
            const uint8_t *p = xfr4 + ((size_t)py * W + px) * 4;
            const uint8_t *q = xfr3 + ((size_t)py * W + px) * 4;
            if (p[0] != q[0] || p[1] != q[1] || p[2] != q[2] || p[3] != q[3]) xmd++;
            if (p[0] != (uint8_t)(bits & 255u)) xmw++;
            else if (p[1] != (uint8_t)((bits >> 8) & 255u)) xmw++;
            else if (p[2] != (uint8_t)((bits >> 16) & 255u)) xmw++;
            else if (p[3] != 255u) xmw++;
        }
    }
    printf("[hdcheck] X5 multi-dispatch changed-vs-X4=%d winbig-oracle mismatches=%d\n", xmd, xmw);
    CHECK(xmd == W * H, "X5 later dispatch fully replaced the earlier one (queue ordering)");
    CHECK(xmw == 0, "X5 frame == winbig oracle EXACT (later dispatch wins)");

    // X6. PARTIAL-UPDATE CONTAINMENT (the copy-geometry teeth): n=1540 =
    // rows_full 6 + rem 4 - the TWO-BOX copy path (full rows as one box + the
    // remainder row as a second box at offset 6*1024 / origin (0,6,0)) with a
    // PIXEL-VISIBLE remainder (probed ti=1538 at (0,1) lands in the remainder).
    // Texels [0,1540) take 2*(ti+1000)+1; texels >= 1540 keep X5's 2*ti+1.
    // Expected: changed=65 (row py=0's 64 pixels + (0,1)), unchanged=4031 - a
    // wrong row count OR a missing remainder box fires the oracle.
    CHECK(nh3d_compute_to_texture_3d(wsmall, XN_SMALL) == 0, "X6 partial bridge rc");
    CHECK(nh3d_compute_view_render_3d(1) == 0, "X6 partial view render rc");
    CHECK(nh_composite() == 0, "X6 partial composite");
    static uint8_t xfr5[W * H * 4];
    CHECK(nh_copy_pixels(xfr5, (size_t)(W * H * 4)) == 0, "X6 partial copy");
    int xpc = 0, xpu = 0, xpo = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            int tx = ((2 * px + 1) * 256) / (2 * W);   // floor((px+0.5)*256/W) exact-int
            int ty = ((2 * py + 1) * 256) / (2 * H);
            uint64_t ti = (uint64_t)ty * 256u + (uint64_t)tx;
            float ov = (ti < (uint64_t)XN_SMALL) ? (2.0f * ((float)ti + 1000.0f) + 1.0f)
                                                 : (2.0f * (float)ti + 1.0f);
            uint32_t bits; memcpy(&bits, &ov, 4);
            const uint8_t *p = xfr5 + ((size_t)py * W + px) * 4;
            const uint8_t *q = xfr4 + ((size_t)py * W + px) * 4;
            if (p[0] != q[0] || p[1] != q[1] || p[2] != q[2] || p[3] != q[3]) xpc++;
            else xpu++;
            if (p[0] != (uint8_t)(bits & 255u)) xpo++;
            else if (p[1] != (uint8_t)((bits >> 8) & 255u)) xpo++;
            else if (p[2] != (uint8_t)((bits >> 16) & 255u)) xpo++;
            else if (p[3] != 255u) xpo++;
        }
    }
    printf("[hdcheck] X6 partial changed=%d unchanged=%d oracle mismatches=%d\n", xpc, xpu, xpo);
    CHECK(xpc == 65, "X6 changed=65 EXACT (row py=0 + the pixel-visible remainder texel)");
    CHECK(xpu == W * H - 65, "X6 unchanged=4031 EXACT (texels >= n keep their prior content)");
    CHECK(xpo == 0, "X6 partial oracle EXACT (two-box copy geometry correct)");
    // Probe witnesses (greppable): (0,0) ti=514 < 1540 -> 3029.0 = (0,80,61,255)
    // NEW; (0,1) ti=1538 < 1540 -> 5077.0 = (0,168,158,255) NEW (the remainder
    // box made itself visible); (1,1) ti=1542 >= 1540 -> 3085.0 = (0,208,64,255)
    // OLD (containment).
    CHECK(UPXC(xfr5, 0, 0, 0) == 0 && UPXC(xfr5, 0, 0, 1) == 80 && UPXC(xfr5, 0, 0, 2) == 61,
          "X6 probe (0,0) EXACT new (0,80,61)");
    CHECK(UPXC(xfr5, 0, 1, 0) == 0 && UPXC(xfr5, 0, 1, 1) == 168 && UPXC(xfr5, 0, 1, 2) == 158,
          "X6 probe (0,1) EXACT new-remainder (0,168,158)");
    CHECK(UPXC(xfr5, 1, 1, 0) == 0 && UPXC(xfr5, 1, 1, 1) == 208 && UPXC(xfr5, 1, 1, 2) == 64,
          "X6 probe (1,1) EXACT old-containment (0,208,64)");

    // X7. refusal battery (fail-closed, no GPU work, no counter movement):
    // NULL host (core), NULL in, n=0, n>cap -> rc 1. The n>cap case passes the
    // WN-sized `win` buffer: the core refuses on the COUNT before any read, so
    // no out-of-bounds access occurs (the W4 discipline).
    int xgenR = nh3d_error_gen();
    CHECK(nh3d_compute_to_texture(NULL, winbig, XN_BIG) == 1, "X7 NULL host refused (core)");
    CHECK(nh3d_compute_to_texture_3d(NULL, XN_BIG) == 1, "X7 NULL in refused");
    CHECK(nh3d_compute_to_texture_3d(winbig, 0) == 1, "X7 n=0 refused");
    CHECK(nh3d_compute_to_texture_3d(win, NH3D_COMPUTE_MAX_ELEMS_LOCAL + 1u) == 1, "X7 n>cap refused");
    CHECK(nh3d_error_gen() == xgenR, "X7 refusals left the counter unchanged");

    // X8. NEUTRALITY (the W5 shape): render the standing quad scene (frame A),
    // run interop ops (a small bridge + a view render - exercising the lane
    // BETWEEN the renders), render the SAME scene again (frame B) - A must be
    // BYTE-IDENTICAL to B (the interop lane leaves the render lane untouched;
    // the render lane's own determinism was pinned by V4/W5, so a divergence
    // here indicts the interop lane specifically).
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "X8 frameA draw rc");
    CHECK(nh_composite() == 0, "X8 frameA composite");
    static uint8_t xfrA[W * H * 4];
    CHECK(nh_copy_pixels(xfrA, (size_t)(W * H * 4)) == 0, "X8 frameA copy");
    // Non-vacuity: frame A's center must carry quad content, not the clear
    // color (the W5 sanity-check discipline).
    CHECK(!(UPXC(xfrA, 32, 32, 0) == 6 && UPXC(xfrA, 32, 32, 1) == 3 && UPXC(xfrA, 32, 32, 2) == 3),
          "X8 frameA center is quad content (non-vacuity)");
    CHECK(nh3d_compute_to_texture_3d(win, WN) == 0, "X8 interop bridge rc");
    CHECK(nh3d_compute_view_render_3d(1) == 0, "X8 interop view render rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "X8 frameB draw rc");
    CHECK(nh_composite() == 0, "X8 frameB composite");
    static uint8_t xfrB[W * H * 4];
    CHECK(nh_copy_pixels(xfrB, (size_t)(W * H * 4)) == 0, "X8 frameB copy");
    int xnd = 0;
    for (size_t k = 0; k < sizeof(xfrA); k++) { if (xfrA[k] != xfrB[k]) xnd++; }
    printf("[hdcheck] X8 neutrality framediff=%d\n", xnd);
    CHECK(xnd == 0, "X8 render lane BYTE-IDENTICAL across interop (neutrality)");

    // X9. terminal hygiene: the final error-counter snapshot must still equal the
    // X0 baseline (the WHOLE interop section - creation + every dispatch + every
    // copy + every refusal - fired ZERO Path-A errors on the clean path).
    CHECK(nh3d_error_gen() == xgen0, "X9 error counter STILL at the X0 baseline (whole-section gate sanity)");

    // Y. Arc C stateful particle integrator + consumer (deepening part 3). Runs
    // LAST (R101-R117 neutrality convention). The compute arc's gap-list item 1
    // (the P2 stretch) closed: the engine's first STATEFUL GPU-COMPUTE lane -
    // position/velocity state PERSISTS in module-owned storage buffers across
    // dispatches (semi-implicit Euler + reflect-at-bounds guard), advanced one
    // frame per call and CONSUMED by the render lane through the proven R127
    // interop path (a dedicated particle-view pipeline draws box-test distance-
    // field dots from the bridged positions). The P0 probe record lives in
    // render3d_common.h's particle section (the RMW feedback validates cleanly;
    // consecutive dispatches across submits see prior writes; the planar layout
    // fits 32768 particles at the cap; the over-capacity dispatch class is
    // SILENT GPU-side - the C-side count guard is load-bearing; the box-test
    // view oracle is EXACT). Schedule: NP=130 particles on a DYADIC-EXACT
    // schedule (every position/velocity a multiple of 1/64 with a 24-bit-safe
    // mantissa; dt/g a power-of-two-friendly pair): the CPU mirror is EXACT
    // (zero FMA exposure - every product exactly representable). Seed: x_i =
    // ((i%64)+0.5)/64 (columns 0.5..63.5), y_i = ((i/64)*4+8.5)/64 (rows
    // 8.5/12.5/16.5), vy = 0.25, gy = 0.25, bounds = 1.0, dt = 0.5. K = 2*NP =
    // 260 bridge samples = ONE full row + 4 remainder pixels -> the TWO-BOX
    // copy geometry exercised (particles 128/129 land in the remainder box).
    // Witnesses:
    // Y0 hygiene (error-counter baseline; gi passthrough re-asserted).
    // Y1 PRE-LANE refusals (U2 forms): step/bridge/readback/view BEFORE the
    //    seed refuse closed (rc 1 / 0-count, counter unchanged - they never
    //    integrate or sample undefined state); NULL-host core forms; the
    //    parameter battery (dt=0/<0, bounds=0/<0, NaN dt/gx/gy/bounds, n=0,
    //    n>cap, clear_first out of domain).
    // Y2 first seed + step + readback (the lazy gated creations happen HERE):
    //    the CPU mirror matches EXACTLY element-wise ([pos|vel] layout) + probe
    //    witnesses (x=0.5/64 unchanged, y=20.5/64 after one step, vy=0.375) +
    //    the counter UNCHANGED across creation + dispatch (gate sanity).
    // Y3 MULTI-FRAME STATEFULNESS + motion: step to frame 4 (the bounce frames -
    //    row 2 bounces at frame 3, rows 0/1 at frame 4), the mirror matches at
    //    EVERY frame (the feedback loop: dispatch N sees dispatch N-1's writes)
    //    AND the frame-4 state differs from frame-0 on the y+vy lanes (260
    //    samples - a stateless kernel fails this).
    // Y4 CONTAINMENT: frames 5-8 keep every position within [0,bounds]
    //    (violations=0) + the mirror stays EXACT (sustained containment; the
    //    bounce branches were pinned by Y3's frames 3-4).
    // Y5 determinism (re-seed + re-run the full schedule -> readback diff=0).
    // Y6 particle bridge + particle view + the EXACT box-test pixel oracle
    //    (two-box geometry: lit census + per-pixel white/black match, NO
    //    tolerance) + Y6b PIXEL MOTION (frame 3 differs from frame 0 - disjoint
    //    row-bands - + its own oracle).
    // Y7 NEUTRALITY (the W5/X8 shape): mesh frame A, particle ops, mesh frame B
    //    - A == B BYTE-IDENTICAL (framediff=0) + non-vacuity.
    // Y8 terminal hygiene (the counter still at the Y0 baseline).
    //
    // Y0. hygiene: snapshot the error counter (the particle creation windows
    // must leave it untouched on the clean path) and re-assert the gi
    // passthrough (the fs_comp pure-passthrough precondition).
    int ygen0 = nh3d_error_gen();
    nh_set_gi(1.0f);
    enum { YN = 130 };   // K = 2*YN = 260 = ONE full row + 4 remainder pixels
    static float ypos[YN * 2], yvel[YN * 2];    // seed state
    static float mpos[YN * 2], mvel[YN * 2];    // CPU mirror state
    static float yret[YN * 4], yfr0[YN * 4], yfrA[YN * 4], yfrB[YN * 4];
    for (int i = 0; i < YN; i++) {
        ypos[i * 2 + 0] = ((float)(i % 64) + 0.5f) / 64.0f;          // columns 0.5..63.5 /64
        ypos[i * 2 + 1] = ((float)(i / 64) * 4.0f + 8.5f) / 64.0f;   // rows 8.5/12.5/16.5 /64
        yvel[i * 2 + 0] = 0.0f;
        yvel[i * 2 + 1] = 0.25f;
    }
    memcpy(mpos, ypos, sizeof(ypos));
    memcpy(mvel, yvel, sizeof(yvel));
    const float YDT = 0.5f, YGX = 0.0f, YGY = 0.25f, YB = 1.0f;

    // Y1. PRE-LANE refusals (the U2-precedent fail-closed forms): step/bridge/
    // readback/view BEFORE any seed refuse closed (the lane is not live - they
    // never integrate or sample undefined state). Plus the NULL-host core forms
    // and the parameter battery. The counter stays put.
    int ygen1 = nh3d_error_gen();
    CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, YB) == 1, "Y1 step pre-seed refused (U2 form)");
    CHECK(nh3d_compute_particles_to_texture_3d(1) == 1, "Y1 bridge pre-seed refused (U2 form)");
    CHECK(nh3d_compute_particles_view_render_3d(1, 1) == 1, "Y1 view pre-bridge refused (U2 form)");
    CHECK(nh3d_compute_particles_readback_3d(yret, (uint64_t)(YN * 4)) == 0, "Y1 readback pre-seed refused (U2 form)");
    CHECK(nh3d_compute_particles_seed(NULL, ypos, yvel, YN) == 1, "Y1 NULL host seed refused (core)");
    CHECK(nh3d_compute_particles_step(NULL, YDT, YGX, YGY, YB) == 1, "Y1 NULL host step refused (core)");
    CHECK(nh3d_compute_particles_readback(NULL, yret, (uint64_t)(YN * 4)) == 0, "Y1 NULL host readback refused (core)");
    CHECK(nh3d_compute_particles_to_texture(NULL, 1) == 1, "Y1 NULL host bridge refused (core)");
    CHECK(nh3d_compute_particles_view_render(NULL, 1, 1) == 1, "Y1 NULL host view refused (core)");
    CHECK(nh3d_compute_particles_step_3d(0.0f, YGX, YGY, YB) == 1, "Y1 dt=0 refused");
    CHECK(nh3d_compute_particles_step_3d(-1.0f, YGX, YGY, YB) == 1, "Y1 dt<0 refused");
    CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, 0.0f) == 1, "Y1 bounds=0 refused");
    CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, -1.0f) == 1, "Y1 bounds<0 refused");
    float ynan = 0.0f / 0.0f;
    CHECK(nh3d_compute_particles_step_3d(ynan, YGX, YGY, YB) == 1, "Y1 NaN dt refused");
    CHECK(nh3d_compute_particles_step_3d(YDT, ynan, YGY, YB) == 1, "Y1 NaN gx refused");
    CHECK(nh3d_compute_particles_step_3d(YDT, YGX, ynan, YB) == 1, "Y1 NaN gy refused");
    CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, ynan) == 1, "Y1 NaN bounds refused");
    CHECK(nh3d_compute_particles_view_render_3d(0, 1) == 1, "Y1 view n=0 refused");
    CHECK(nh3d_compute_particles_view_render_3d(NH3D_PARTICLE_MAX_LOCAL + 1u, 1) == 1, "Y1 view n>cap refused");
    CHECK(nh3d_compute_particles_view_render_3d(1, 2) == 1, "Y1 view clear_first=2 refused");
    CHECK(nh3d_compute_particles_to_texture_3d(0) == 1, "Y1 bridge n=0 refused");
    CHECK(nh3d_compute_particles_to_texture_3d(NH3D_PARTICLE_MAX_LOCAL + 1u) == 1, "Y1 bridge n>cap refused");
    CHECK(nh3d_error_gen() == ygen1, "Y1 refusals left the counter unchanged");

    // Y2. first seed + step + readback: the lazy gated creations (module/
    // pipeline/buffers/bind group) happen inside the seed call. The oracle is
    // EXACT against the CPU mirror (op-for-op: v += a*dt THEN p += v*dt with
    // the UPDATED v, reflect-at-bounds guard; [pos(2n) | vel(2n)] layout).
    CHECK(nh3d_compute_particles_seed_3d(ypos, yvel, YN) == 0, "Y2 seed rc");
    CHECK(nh3d_error_gen() == ygen1, "Y2 seed error counter UNCHANGED (clean creation - gate sanity)");
    CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, YB) == 0, "Y2 step1 rc");
    int yrn = nh3d_compute_particles_readback_3d(yret, (uint64_t)(YN * 4));
    CHECK(yrn == YN * 4, "Y2 readback COUNT form (520 f32)");
    CHECK(nh3d_error_gen() == ygen1, "Y2 step+readback error counter UNCHANGED (gate sanity)");
    for (int i = 0; i < YN; i++) {
        float *mp = mpos + i * 2, *mv = mvel + i * 2;
        mv[0] = mv[0] + YGX * YDT;
        mv[1] = mv[1] + YGY * YDT;
        mp[0] = mp[0] + mv[0] * YDT;
        mp[1] = mp[1] + mv[1] * YDT;
        if (mp[0] < 0.0f || mp[0] > YB) { mp[0] = mp[0] < 0.0f ? 0.0f : YB; mv[0] = -mv[0]; }
        if (mp[1] < 0.0f || mp[1] > YB) { mp[1] = mp[1] < 0.0f ? 0.0f : YB; mv[1] = -mv[1]; }
    }
    int yof = 0;
    for (int k = 0; k < YN * 4; k++) {
        float expv = (k < YN * 2) ? mpos[k] : mvel[k - YN * 2];
        if (yret[k] != expv) yof++;
    }
    printf("[hdcheck] Y2 oracle mismatches=%d\n", yof);
    CHECK(yof == 0, "Y2 oracle EXACT (mirror matches element-wise, [pos|vel])");
    // Probe witnesses (greppable exact values): particle 0 x unchanged (0.5/64
    // = 0.0078125), y = 20.5/64 = 0.3203125 after one step (8.5+12 /64), vy =
    // 0.375 (0.25 + 0.125) - the velocity lane proves v += a*dt happened.
    CHECK(yret[0] == 0.0078125f && yret[1] == 0.3203125f && yret[YN * 2 + 1] == 0.375f,
          "Y2 probe oracles EXACT (x=0.5/64, y=20.5/64, vy=0.375)");

    // Y3. MULTI-FRAME STATEFULNESS + motion: re-seed fresh, capture the frame-0
    // state, then step 4 frames with the mirror + oracle at EVERY frame (the
    // feedback loop: dispatch N sees dispatch N-1's writes via queue ordering).
    // The bounces fire inside this window (row 2 at frame 3, rows 0/1 at frame
    // 4) - the mirror pins the clamp+flip branches exactly. The frame-4 state
    // must DIFFER from frame-0 on the y+vy lanes (2*YN = 260 samples - a
    // stateless kernel that recomputed from the seed would fail this).
    CHECK(nh3d_compute_particles_seed_3d(ypos, yvel, YN) == 0, "Y3 reseed rc");
    memcpy(mpos, ypos, sizeof(ypos));
    memcpy(mvel, yvel, sizeof(yvel));
    CHECK(nh3d_compute_particles_readback_3d(yfr0, (uint64_t)(YN * 4)) == YN * 4, "Y3 frame0 readback");
    int ymm = 0, ymo = 0;
    for (int f = 1; f <= 4; f++) {
        CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, YB) == 0, "Y3 step rc");
        for (int i = 0; i < YN; i++) {
            float *mp = mpos + i * 2, *mv = mvel + i * 2;
            mv[0] = mv[0] + YGX * YDT;
            mv[1] = mv[1] + YGY * YDT;
            mp[0] = mp[0] + mv[0] * YDT;
            mp[1] = mp[1] + mv[1] * YDT;
            if (mp[0] < 0.0f || mp[0] > YB) { mp[0] = mp[0] < 0.0f ? 0.0f : YB; mv[0] = -mv[0]; }
            if (mp[1] < 0.0f || mp[1] > YB) { mp[1] = mp[1] < 0.0f ? 0.0f : YB; mv[1] = -mv[1]; }
        }
        CHECK(nh3d_compute_particles_readback_3d(yret, (uint64_t)(YN * 4)) == YN * 4, "Y3 readback rc");
        int fmis = 0;
        for (int k = 0; k < YN * 4; k++) {
            float expv = (k < YN * 2) ? mpos[k] : mvel[k - YN * 2];
            if (yret[k] != expv) fmis++;
        }
        ymm += fmis;
        if (f == 4) {
            for (int i = 0; i < YN; i++) {
                if (yret[i * 2 + 1] != yfr0[i * 2 + 1]) ymo++;
                if (yret[YN * 2 + i * 2 + 1] != yfr0[YN * 2 + i * 2 + 1]) ymo++;
            }
        }
    }
    printf("[hdcheck] Y3 multi-frame mismatches=%d motion=%d\n", ymm, ymo);
    CHECK(ymm == 0, "Y3 mirror oracle EXACT at every frame (stateful feedback)");
    CHECK(ymo == 2 * YN, "Y3 motion witness EXACT (y+vy lanes differ from frame-0)");

    // Y4. CONTAINMENT: frames 5-8 keep every position within [0,bounds] at
    // EVERY frame (violations=0) + the mirror stays EXACT (sustained
    // containment; the bounce branches were pinned by Y3's frames 3-4 - a
    // kernel missing the guard would breach bounds here OR fail Y3's oracle).
    int yviol = 0, ymm2 = 0;
    for (int f = 5; f <= 8; f++) {
        CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, YB) == 0, "Y4 step rc");
        for (int i = 0; i < YN; i++) {
            float *mp = mpos + i * 2, *mv = mvel + i * 2;
            mv[0] = mv[0] + YGX * YDT;
            mv[1] = mv[1] + YGY * YDT;
            mp[0] = mp[0] + mv[0] * YDT;
            mp[1] = mp[1] + mv[1] * YDT;
            if (mp[0] < 0.0f || mp[0] > YB) { mp[0] = mp[0] < 0.0f ? 0.0f : YB; mv[0] = -mv[0]; }
            if (mp[1] < 0.0f || mp[1] > YB) { mp[1] = mp[1] < 0.0f ? 0.0f : YB; mv[1] = -mv[1]; }
        }
        CHECK(nh3d_compute_particles_readback_3d(yret, (uint64_t)(YN * 4)) == YN * 4, "Y4 readback rc");
        for (int k = 0; k < YN * 4; k++) {
            float expv = (k < YN * 2) ? mpos[k] : mvel[k - YN * 2];
            if (yret[k] != expv) ymm2++;
        }
        for (int i = 0; i < YN; i++) {
            float gx2 = yret[i * 2 + 0];
            float gy2 = yret[i * 2 + 1];
            if (gx2 < 0.0f || gx2 > YB) yviol++;
            if (gy2 < 0.0f || gy2 > YB) yviol++;
        }
    }
    printf("[hdcheck] Y4 violations=%d mirror mismatches=%d\n", yviol, ymm2);
    CHECK(yviol == 0, "Y4 containment EXACT (all positions within bounds every frame)");
    CHECK(ymm2 == 0, "Y4 mirror oracle EXACT (frames 5-8)");

    // Y5. determinism: capture the frame-8 state, re-seed + re-run the full
    // 8-frame schedule -> the readback must be BYTE-IDENTICAL (diff=0; the
    // double-run discipline - no clock/state drift in the lane).
    CHECK(nh3d_compute_particles_readback_3d(yfrA, (uint64_t)(YN * 4)) == YN * 4, "Y5 frameA readback");
    CHECK(nh3d_compute_particles_seed_3d(ypos, yvel, YN) == 0, "Y5 reseed rc");
    for (int f = 0; f < 8; f++) {
        CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, YB) == 0, "Y5 step rc");
    }
    CHECK(nh3d_compute_particles_readback_3d(yfrB, (uint64_t)(YN * 4)) == YN * 4, "Y5 frameB readback");
    int ydd = 0;
    for (int k = 0; k < YN * 4; k++) { if (yfrA[k] != yfrB[k]) ydd++; }
    printf("[hdcheck] Y5 determinism diff=%d\n", ydd);
    CHECK(ydd == 0, "Y5 double-run BYTE-IDENTICAL (determinism)");

    // Y6. particle bridge + particle view + the EXACT box-test pixel oracle.
    // Re-seed fresh (frame-0 state), bridge n=YN (K = 260 = ONE full row + 4
    // remainder pixels -> the TWO-BOX copy geometry; particles 128/129 land in
    // the remainder box - a missing remainder box misplaces THEIR dots and
    // fires the oracle), render the dot field, and scan EVERY pixel: lit
    // (255,255,255,255) iff SOME particle has |(bx+0.5)/64-x| < 0.02 AND
    // |(by+0.5)/64-y| < 0.02; else (0,0,0,255). NO tolerance (the P0 probe
    // proved the reconstruction byte-exact + the UNORM round-trip exact).
    CHECK(nh3d_compute_particles_seed_3d(ypos, yvel, YN) == 0, "Y6 reseed rc");
    CHECK(nh3d_compute_particles_to_texture_3d(YN) == 0, "Y6 bridge rc");
    CHECK(nh3d_error_gen() == ygen1, "Y6 bridge error counter UNCHANGED (gate sanity)");
    CHECK(nh3d_compute_particles_view_render_3d(YN, 1) == 0, "Y6 view render rc");
    CHECK(nh_composite() == 0, "Y6 composite");
    static uint8_t yfr[W * H * 4];
    CHECK(nh_copy_pixels(yfr, (size_t)(W * H * 4)) == 0, "Y6 copy");
    int yolit = 0, yoof = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            float qx = ((float)px + 0.5f) / 64.0f;
            float qy = ((float)py + 0.5f) / 64.0f;
            int lit = 0;
            for (int i = 0; i < YN; i++) {
                float dx = qx - ypos[i * 2]; if (dx < 0.0f) dx = -dx;
                float dy = qy - ypos[i * 2 + 1]; if (dy < 0.0f) dy = -dy;
                if (dx < 0.02f && dy < 0.02f) { lit = 1; break; }
            }
            const uint8_t *p = yfr + ((size_t)py * W + px) * 4;
            int got = (p[0] > 128);
            if (got) yolit++;
            if (got != lit) yoof++;
            if (p[3] != 255u) yoof++;
        }
    }
    printf("[hdcheck] Y6 lit=%d oracle mismatches=%d\n", yolit, yoof);
    CHECK(yoof == 0, "Y6 box-test oracle EXACT (every pixel; two-box bridge geometry)");
    // Lit census (measured-then-pinned): row group 0 (64 particles, y=8.5/64)
    // lights 3 rows x 64 cols = 192; group 1 (64 particles, y=12.5/64) another
    // 192; group 2 (ONLY 2 particles at columns 0/1, y=16.5/64) lights 3 rows
    // x 3 cols = 9 -> 393 total. (The overlapping 3-wide column blocks cover
    // all 64 columns for the full rows.)
    CHECK(yolit == 393, "Y6 lit census EXACT (192+192+9: the two full row-groups + the 2-particle group)");

    // Y6b. PIXEL MOTION: step to frame 3 (mirror to the same frame), bridge +
    // render again - the frame must DIFFER from frame-0 (the dots moved: the
    // row-bands are disjoint between the frames) AND match its own box-test
    // oracle (the frame-3 mirror positions). THE TEETH: a bridge that copied
    // stale texture content, or a kernel that did not advance the state, would
    // fail both asserts.
    for (int f = 0; f < 3; f++) {
        CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, YB) == 0, "Y6b step rc");
    }
    memcpy(mpos, ypos, sizeof(ypos));
    memcpy(mvel, yvel, sizeof(yvel));
    for (int f = 0; f < 3; f++) {
        for (int i = 0; i < YN; i++) {
            float *mp = mpos + i * 2, *mv = mvel + i * 2;
            mv[0] = mv[0] + YGX * YDT;
            mv[1] = mv[1] + YGY * YDT;
            mp[0] = mp[0] + mv[0] * YDT;
            mp[1] = mp[1] + mv[1] * YDT;
            if (mp[0] < 0.0f || mp[0] > YB) { mp[0] = mp[0] < 0.0f ? 0.0f : YB; mv[0] = -mv[0]; }
            if (mp[1] < 0.0f || mp[1] > YB) { mp[1] = mp[1] < 0.0f ? 0.0f : YB; mv[1] = -mv[1]; }
        }
    }
    CHECK(nh3d_compute_particles_to_texture_3d(YN) == 0, "Y6b bridge rc");
    CHECK(nh3d_compute_particles_view_render_3d(YN, 1) == 0, "Y6b view render rc");
    CHECK(nh_composite() == 0, "Y6b composite");
    static uint8_t yfr2[W * H * 4];
    CHECK(nh_copy_pixels(yfr2, (size_t)(W * H * 4)) == 0, "Y6b copy");
    int ymd = 0, ym2 = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            float qx = ((float)px + 0.5f) / 64.0f;
            float qy = ((float)py + 0.5f) / 64.0f;
            int lit = 0;
            for (int i = 0; i < YN; i++) {
                float dx = qx - mpos[i * 2]; if (dx < 0.0f) dx = -dx;
                float dy = qy - mpos[i * 2 + 1]; if (dy < 0.0f) dy = -dy;
                if (dx < 0.02f && dy < 0.02f) { lit = 1; break; }
            }
            const uint8_t *p = yfr2 + ((size_t)py * W + px) * 4;
            const uint8_t *q = yfr + ((size_t)py * W + px) * 4;
            if (p[0] != q[0] || p[1] != q[1] || p[2] != q[2] || p[3] != q[3]) ymd++;
            int got = (p[0] > 128);
            if (got != lit) ym2++;
            if (p[3] != 255u) ym2++;
        }
    }
    printf("[hdcheck] Y6b pixel motion changed=%d oracle mismatches=%d\n", ymd, ym2);
    // Pixel-motion census (measured-then-pinned; ymd counts PIXELS): frame-0
    // lights 393 pixels (above), frame-3 lights 192+192+3 = 387 (the row-2
    // group bounced at frame 3 -> y=1.0 -> a SINGLE row band x its 3 columns);
    // the bands are disjoint between the frames -> symmetric difference
    // 393+387 = 780 changed pixels.
    CHECK(ymd == 780, "Y6b frame differs from frame-0 EXACT (780 pixels: 393+387 disjoint bands)");
    CHECK(ym2 == 0, "Y6b frame-3 oracle EXACT (mirror positions)");

    // Y7. NEUTRALITY (the W5/X8 shape): render the standing quad scene (frame
    // A), run particle ops (seed + step + bridge + view - exercising the lane
    // BETWEEN the renders), render the SAME scene again (frame B) - A must be
    // BYTE-IDENTICAL to B (the particle lane leaves the render lane untouched;
    // the render lane's own determinism was pinned by V4/W5/X8, so a divergence
    // here indicts the particle lane specifically).
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "Y7 frameA draw rc");
    CHECK(nh_composite() == 0, "Y7 frameA composite");
    static uint8_t yfrA2[W * H * 4];
    CHECK(nh_copy_pixels(yfrA2, (size_t)(W * H * 4)) == 0, "Y7 frameA copy");
    CHECK(!(UPXC(yfrA2, 32, 32, 0) == 6 && UPXC(yfrA2, 32, 32, 1) == 3 && UPXC(yfrA2, 32, 32, 2) == 3),
          "Y7 frameA center is quad content (non-vacuity)");
    CHECK(nh3d_compute_particles_seed_3d(ypos, yvel, YN) == 0, "Y7 particle seed rc");
    CHECK(nh3d_compute_particles_step_3d(YDT, YGX, YGY, YB) == 0, "Y7 particle step rc");
    CHECK(nh3d_compute_particles_to_texture_3d(YN) == 0, "Y7 particle bridge rc");
    CHECK(nh3d_compute_particles_view_render_3d(YN, 1) == 0, "Y7 particle view rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "Y7 frameB draw rc");
    CHECK(nh_composite() == 0, "Y7 frameB composite");
    static uint8_t yfrB2[W * H * 4];
    CHECK(nh_copy_pixels(yfrB2, (size_t)(W * H * 4)) == 0, "Y7 frameB copy");
    int ynd = 0;
    for (size_t k = 0; k < sizeof(yfrA2); k++) { if (yfrA2[k] != yfrB2[k]) ynd++; }
    printf("[hdcheck] Y7 neutrality framediff=%d\n", ynd);
    CHECK(ynd == 0, "Y7 render lane BYTE-IDENTICAL across particle ops (neutrality)");

    // Y8. terminal hygiene: the final error-counter snapshot must still equal
    // the Y0 baseline (the WHOLE particle section - creation + every dispatch +
    // every copy + every refusal - fired ZERO Path-A errors on the clean path).
    CHECK(nh3d_error_gen() == ygen0, "Y8 error counter STILL at the Y0 baseline (whole-section gate sanity)");

    // ========================================================================
    // SECTION Z (Arc C deepening part 4): TILED PARTICLE FIELD PASS + INDIRECT
    // DISPATCH. The R128 box-test view's O(count)-texture-loads-PER-FRAGMENT
    // cost is replaced by a coverage field pass (a second compute stage - one
    // thread per texel of the FIXED 256x256 field, reading the particle state
    // buffer directly - writes a per-texel binary coverage flag; the proven
    // CopyBufferToTexture bridge carries it to a DEDICATED coverage texture;
    // the view samples ONCE PER FRAGMENT - O(1) regardless of population), and
    // the indirect-dispatch mechanism (DispatchWorkgroupsIndirect - GPU-driven
    // counts / LOD) lands as the step entry's twin (args buffer COPY_DST|
    // INDIRECT rewritten from the seeded count on every call; the kernel is the
    // R128 integrator VERBATIM). Schedule: the Y schedule verbatim (DYADIC-
    // EXACT - the CPU mirror is EXACT, zero FMA exposure). Witnesses:
    // Z0 hygiene (error-counter baseline; gi passthrough re-asserted).
    // Z1 refusals: NULL-host core forms (cover/cover-view/step-indirect), the
    //    step-indirect parameter battery (dt=0/<0, bounds=0/<0, NaN dt/gx/gy/
    //    bounds), cover-view clear_first out of domain, cover-view BEFORE cover
    //    (U2 form - the coverage texture is NULL here; the pre-seed U2 forms
    //    are pinned by the separate "zpre" fresh-process run). Counter unchanged.
    // Z2 seed + cover + cover-view + the EXACT coverage pixel oracle: frame
    //    pixel (bx,by) lit iff the coverage texel at the NEAREST-SAMPLING
    //    mapping (tx = floor((bx+0.5)*256/W), ty likewise) is 1.0, where the
    //    texel is lit iff SOME seeded particle box-hits its center (abs+compare
    //    only - NO tolerance); lit census + non-vacuity; the counter UNCHANGED
    //    across the lazy creations + dispatch (gate sanity).
    // Z3 PIXEL MOTION through the coverage path: step to frame 3 (mirror to the
    //    same frame), cover again - the frame DIFFERS from Z2's (the dots moved)
    //    AND matches its own coverage oracle (frame-3 mirror positions). THE
    //    TEETH: a stale coverage field (cover not re-run) or a kernel that did
    //    not advance the state would fail both asserts.
    // Z4 PRODUCTION-SCALE WITNESS: 1024 particles (32x32 grid, dyadic-exact)
    //    through the coverage path - the scale the R128 box-test view cannot
    //    carry; the SAME element-wise oracle (the O(field x count) work lives
    //    GPU-side, fully parallel - the P0 probe measured ~1.5 ms at this scale).
    // Z5 INDIRECT EQUIVALENCE: reseed + 4 steps via step_indirect -> the state
    //    matches the CPU mirror EXACTLY element-wise ([pos|vel]); a TWIN run
    //    (reseed + 4 regular steps) is BYTE-IDENTICAL to the indirect state
    //    (diff=0 - the strongest witness: same kernel, different dispatch
    //    mechanism). Counter unchanged (the args-buffer creation is clean).
    // Z6 NEUTRALITY (the W5/Y7 shape): mesh frame A, part-4 ops (seed +
    //    step-indirect + cover + cover-view), mesh frame B - A == B BYTE-
    //    IDENTICAL (framediff=0) + non-vacuity.
    // Z7 terminal hygiene (the counter still at the Z0 baseline).
    // ========================================================================

    // Z0. hygiene: snapshot the error counter (the part-4 creation windows must
    // leave it untouched on the clean path) and re-assert the gi passthrough.
    int zgen0 = nh3d_error_gen();
    nh_set_gi(1.0f);
    enum { ZN = 130 };   // the Y schedule verbatim
    static float zpos[ZN * 2], zvel[ZN * 2];       // seed state
    static float zmir[ZN * 2], zvmir[ZN * 2];      // CPU mirror state
    static float zret[ZN * 4], zret2[ZN * 4];      // readback buffers
    for (int i = 0; i < ZN; i++) {
        zpos[i * 2 + 0] = ((float)(i % 64) + 0.5f) / 64.0f;          // columns 0.5..63.5 /64
        zpos[i * 2 + 1] = ((float)(i / 64) * 4.0f + 8.5f) / 64.0f;   // rows 8.5/12.5/16.5 /64
        zvel[i * 2 + 0] = 0.0f;
        zvel[i * 2 + 1] = 0.25f;
    }
    const float ZDT = 0.5f, ZGX = 0.0f, ZGY = 0.25f, ZB = 1.0f;

    // Z1. refusals: the NULL-host core forms + the step-indirect parameter
    // battery + the cover-view domain checks. The pre-seed U2 forms (cover /
    // step-indirect BEFORE any seed) are pinned by the "zpre" fresh-process run
    // (the lane is LIVE here from section Y); the cover-view-before-cover U2
    // form IS testable here (the coverage texture is NULL until Z2).
    int zgen1 = nh3d_error_gen();
    CHECK(nh3d_compute_particles_cover(NULL) == 1, "Z1 NULL host cover refused (core)");
    CHECK(nh3d_compute_particles_cover_view_render(NULL, 1) == 1, "Z1 NULL host cover-view refused (core)");
    CHECK(nh3d_compute_particles_step_indirect(NULL, ZDT, ZGX, ZGY, ZB) == 1, "Z1 NULL host step-indirect refused (core)");
    CHECK(nh3d_compute_particles_cover_view_render_3d(1) == 1, "Z1 cover-view pre-cover refused (U2 form)");
    CHECK(nh3d_compute_particles_step_indirect_3d(0.0f, ZGX, ZGY, ZB) == 1, "Z1 step-indirect dt=0 refused");
    CHECK(nh3d_compute_particles_step_indirect_3d(-1.0f, ZGX, ZGY, ZB) == 1, "Z1 step-indirect dt<0 refused");
    CHECK(nh3d_compute_particles_step_indirect_3d(ZDT, ZGX, ZGY, 0.0f) == 1, "Z1 step-indirect bounds=0 refused");
    CHECK(nh3d_compute_particles_step_indirect_3d(ZDT, ZGX, ZGY, -1.0f) == 1, "Z1 step-indirect bounds<0 refused");
    float znan = 0.0f / 0.0f;
    CHECK(nh3d_compute_particles_step_indirect_3d(znan, ZGX, ZGY, ZB) == 1, "Z1 step-indirect NaN dt refused");
    CHECK(nh3d_compute_particles_step_indirect_3d(ZDT, znan, ZGY, ZB) == 1, "Z1 step-indirect NaN gx refused");
    CHECK(nh3d_compute_particles_step_indirect_3d(ZDT, ZGX, znan, ZB) == 1, "Z1 step-indirect NaN gy refused");
    CHECK(nh3d_compute_particles_step_indirect_3d(ZDT, ZGX, ZGY, znan) == 1, "Z1 step-indirect NaN bounds refused");
    CHECK(nh3d_compute_particles_cover_view_render_3d(2) == 1, "Z1 cover-view clear_first=2 refused");
    CHECK(nh3d_error_gen() == zgen1, "Z1 refusals left the counter unchanged");

    // Z2. seed + cover + cover-view + the EXACT coverage pixel oracle. The
    // lazy gated creations happen HERE (the coverage lane + texture + view
    // pipeline); the counter must stay put across them (gate sanity). Oracle:
    // frame pixel (bx,by) lit iff the coverage texel at the nearest-sampling
    // mapping is 1.0; the texel is lit iff SOME seeded particle (frame-0 seed
    // positions - no steps yet) box-hits the texel center (radius 0.02 - the
    // NH3D_PARTICLE_VIEW_RADIUS convention). At the 64x64 frame the mapping is
    // tx = 4*bx+2, ty = 4*by+2 (exact integers - the truncating cast is safe;
    // the P0 probe proved the mapping against the GPU's nearest sampling).
    int zgen2 = nh3d_error_gen();
    CHECK(nh3d_compute_particles_seed_3d(zpos, zvel, ZN) == 0, "Z2 seed rc");
    CHECK(nh3d_compute_particles_cover_3d() == 0, "Z2 cover rc");
    CHECK(nh3d_error_gen() == zgen2, "Z2 cover error counter UNCHANGED (clean creation - gate sanity)");
    CHECK(nh3d_compute_particles_cover_view_render_3d(1) == 0, "Z2 cover-view rc");
    CHECK(nh_composite() == 0, "Z2 composite");
    static uint8_t zfr[W * H * 4];
    CHECK(nh_copy_pixels(zfr, (size_t)(W * H * 4)) == 0, "Z2 copy");
    int zulit = 0, zoof = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            float uvx = ((float)px + 0.5f) / 64.0f;
            float uvy = ((float)py + 0.5f) / 64.0f;
            uint32_t tx = (uint32_t)(uvx * 256.0f);
            uint32_t ty = (uint32_t)(uvy * 256.0f);
            int lit = 0;
            for (int i = 0; i < ZN && !lit; i++) {
                float cx = ((float)tx + 0.5f) / 256.0f;
                float cy = ((float)ty + 0.5f) / 256.0f;
                float dx = cx - zpos[i * 2]; if (dx < 0.0f) dx = -dx;
                float dy = cy - zpos[i * 2 + 1]; if (dy < 0.0f) dy = -dy;
                if (dx < 0.02f && dy < 0.02f) lit = 1;
            }
            const uint8_t *p = zfr + ((size_t)py * W + px) * 4;
            int got = (p[0] > 128);
            if (got) zulit++;
            if (got != lit) zoof++;
            if (p[3] != 255u) zoof++;
        }
    }
    printf("[hdcheck] Z2 lit=%d oracle mismatches=%d\n", zulit, zoof);
    CHECK(zoof == 0, "Z2 coverage oracle EXACT (every pixel; nearest-sampling texel mapping)");
    // Lit census (measured-then-pinned): the Y schedule's representative-texel
    // offset (0.125/64 from each pixel center) never crosses the 0.02 radius
    // boundary for dyadic positions, so the coverage-path census EQUALS the
    // R128 box-test census (Y6's 393 = 192+192+9) EXACTLY - the two sampling
    // resolutions agree on this schedule (the P0 probe proved the mapping
    // against the GPU's nearest sampling; this pin proves the census equality).
    CHECK(zulit == 393, "Z2 lit census EXACT (393 = the Y6 census: coverage sampling agrees with the box test on this schedule)");

    // Z3. PIXEL MOTION through the coverage path: step to frame 3 (mirror to
    // the same frame - semi-implicit Euler + reflect guard, the Y6b pattern),
    // cover AGAIN (the field must refresh - a stale field would keep Z2's dots),
    // render + the frame-3 oracle + the frame-diff vs Z2.
    memcpy(zmir, zpos, sizeof(zpos));
    memcpy(zvmir, zvel, sizeof(zvel));
    for (int f = 0; f < 3; f++) {
        CHECK(nh3d_compute_particles_step_3d(ZDT, ZGX, ZGY, ZB) == 0, "Z3 step rc");
        for (int i = 0; i < ZN; i++) {
            float *mp = zmir + i * 2, *mv = zvmir + i * 2;
            mv[0] = mv[0] + ZGX * ZDT;
            mv[1] = mv[1] + ZGY * ZDT;
            mp[0] = mp[0] + mv[0] * ZDT;
            mp[1] = mp[1] + mv[1] * ZDT;
            if (mp[0] < 0.0f || mp[0] > ZB) { mp[0] = mp[0] < 0.0f ? 0.0f : ZB; mv[0] = -mv[0]; }
            if (mp[1] < 0.0f || mp[1] > ZB) { mp[1] = mp[1] < 0.0f ? 0.0f : ZB; mv[1] = -mv[1]; }
        }
    }
    CHECK(nh3d_compute_particles_cover_3d() == 0, "Z3 cover rc");
    CHECK(nh3d_compute_particles_cover_view_render_3d(1) == 0, "Z3 cover-view rc");
    CHECK(nh_composite() == 0, "Z3 composite");
    static uint8_t zfr2[W * H * 4];
    CHECK(nh_copy_pixels(zfr2, (size_t)(W * H * 4)) == 0, "Z3 copy");
    int zmd = 0, zm2 = 0, zl2 = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            float uvx = ((float)px + 0.5f) / 64.0f;
            float uvy = ((float)py + 0.5f) / 64.0f;
            uint32_t tx = (uint32_t)(uvx * 256.0f);
            uint32_t ty = (uint32_t)(uvy * 256.0f);
            int lit = 0;
            for (int i = 0; i < ZN && !lit; i++) {
                float cx = ((float)tx + 0.5f) / 256.0f;
                float cy = ((float)ty + 0.5f) / 256.0f;
                float dx = cx - zmir[i * 2]; if (dx < 0.0f) dx = -dx;
                float dy = cy - zmir[i * 2 + 1]; if (dy < 0.0f) dy = -dy;
                if (dx < 0.02f && dy < 0.02f) lit = 1;
            }
            const uint8_t *p = zfr2 + ((size_t)py * W + px) * 4;
            const uint8_t *q = zfr + ((size_t)py * W + px) * 4;
            if (p[0] != q[0] || p[1] != q[1] || p[2] != q[2] || p[3] != q[3]) zmd++;
            int got = (p[0] > 128);
            if (got) zl2++;
            if (got != lit) zm2++;
            if (p[3] != 255u) zm2++;
        }
    }
    printf("[hdcheck] Z3 changed=%d lit=%d oracle mismatches=%d\n", zmd, zl2, zm2);
    // Pixel-motion census (measured-then-pinned; mirrors Y6b's structure):
    // frame-3 lights 387 (the row-2 group bounced -> a single row band x its
    // 3 columns), the bands are disjoint between the frames -> symmetric
    // difference 393+387 = 780 changed pixels (EQUALS Y6b's 780 - the motion
    // witness is identical across the two sampling paths on this schedule).
    CHECK(zmd == 780, "Z3 frame differs from Z2 EXACT (780 pixels: 393+387 disjoint bands - equals Y6b)");
    CHECK(zm2 == 0, "Z3 frame-3 coverage oracle EXACT (mirror positions)");
    CHECK(zl2 == 387, "Z3 frame-3 lit census EXACT (387: the bounced row-2 group)");

    // Z4. PRODUCTION-SCALE WITNESS: 1024 particles (32x32 grid, dyadic-exact)
    // through the coverage path - the population scale the R128 box-test view
    // cannot carry (O(count)-per-fragment). The SAME element-wise oracle (the
    // O(field x count) work lives GPU-side: 65536 threads x 1024 particles,
    // fully parallel - the P0 probe measured ~1.5 ms at this scale).
    enum { Z4N = 1024 };
    static float z4pos[Z4N * 2], z4vel[Z4N * 2];
    for (int i = 0; i < Z4N; i++) {
        z4pos[i * 2 + 0] = ((float)(i % 32) + 0.5f) / 32.0f;
        z4pos[i * 2 + 1] = ((float)(i / 32) + 0.5f) / 32.0f;
        z4vel[i * 2 + 0] = 0.0f;
        z4vel[i * 2 + 1] = 0.0f;
    }
    CHECK(nh3d_compute_particles_seed_3d(z4pos, z4vel, Z4N) == 0, "Z4 seed rc");
    CHECK(nh3d_compute_particles_cover_3d() == 0, "Z4 cover rc");
    CHECK(nh3d_compute_particles_cover_view_render_3d(1) == 0, "Z4 cover-view rc");
    CHECK(nh_composite() == 0, "Z4 composite");
    static uint8_t zfr4[W * H * 4];
    CHECK(nh_copy_pixels(zfr4, (size_t)(W * H * 4)) == 0, "Z4 copy");
    int z4lit = 0, z4oof = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            float uvx = ((float)px + 0.5f) / 64.0f;
            float uvy = ((float)py + 0.5f) / 64.0f;
            uint32_t tx = (uint32_t)(uvx * 256.0f);
            uint32_t ty = (uint32_t)(uvy * 256.0f);
            int lit = 0;
            for (int i = 0; i < Z4N && !lit; i++) {
                float cx = ((float)tx + 0.5f) / 256.0f;
                float cy = ((float)ty + 0.5f) / 256.0f;
                float dx = cx - z4pos[i * 2]; if (dx < 0.0f) dx = -dx;
                float dy = cy - z4pos[i * 2 + 1]; if (dy < 0.0f) dy = -dy;
                if (dx < 0.02f && dy < 0.02f) lit = 1;
            }
            const uint8_t *p = zfr4 + ((size_t)py * W + px) * 4;
            int got = (p[0] > 128);
            if (got) z4lit++;
            if (got != lit) z4oof++;
            if (p[3] != 255u) z4oof++;
        }
    }
    printf("[hdcheck] Z4 lit=%d oracle mismatches=%d\n", z4lit, z4oof);
    CHECK(z4oof == 0, "Z4 1024-particle coverage oracle EXACT (production-scale witness)");
    // Census (measured-then-pinned): the 32x32 grid's dot spacing (1/32) is
    // BELOW the dot diameter (0.04), so the overlapping dots cover EVERY frame
    // pixel at 64x64 - the full-frame lit count (4096) is the expected census
    // (the element-wise oracle above is the discriminating witness, not the
    // census; the census pins the saturation state).
    CHECK(z4lit == 4096, "Z4 lit census EXACT (4096: the dense grid saturates the frame - overlapping dots)");

    // Z5. INDIRECT EQUIVALENCE: reseed fresh + 4 steps via step_indirect -> the
    // state matches the CPU mirror EXACTLY element-wise ([pos|vel] layout); a
    // TWIN run (reseed + 4 REGULAR steps) is BYTE-IDENTICAL to the indirect
    // state (diff=0 - the strongest witness: same kernel, different dispatch
    // mechanism). The args-buffer creation happens at the FIRST successful
    // step_indirect (CPU-side descriptor validation - the counter stays put).
    CHECK(nh3d_compute_particles_seed_3d(zpos, zvel, ZN) == 0, "Z5 reseed rc");
    memcpy(zmir, zpos, sizeof(zpos));
    memcpy(zvmir, zvel, sizeof(zvel));
    for (int f = 0; f < 4; f++) {
        CHECK(nh3d_compute_particles_step_indirect_3d(ZDT, ZGX, ZGY, ZB) == 0, "Z5 step-indirect rc");
        for (int i = 0; i < ZN; i++) {
            float *mp = zmir + i * 2, *mv = zvmir + i * 2;
            mv[0] = mv[0] + ZGX * ZDT;
            mv[1] = mv[1] + ZGY * ZDT;
            mp[0] = mp[0] + mv[0] * ZDT;
            mp[1] = mp[1] + mv[1] * ZDT;
            if (mp[0] < 0.0f || mp[0] > ZB) { mp[0] = mp[0] < 0.0f ? 0.0f : ZB; mv[0] = -mv[0]; }
            if (mp[1] < 0.0f || mp[1] > ZB) { mp[1] = mp[1] < 0.0f ? 0.0f : ZB; mv[1] = -mv[1]; }
        }
    }
    CHECK(nh3d_compute_particles_readback_3d(zret, (uint64_t)(ZN * 4)) == ZN * 4, "Z5 readback rc");
    int zod = 0;
    for (int k = 0; k < ZN * 4; k++) {
        float want = (k < ZN * 2) ? zmir[k] : zvmir[k - ZN * 2];
        if (zret[k] != want) zod++;
    }
    // Twin: reseed + 4 REGULAR steps -> byte-identical state.
    CHECK(nh3d_compute_particles_seed_3d(zpos, zvel, ZN) == 0, "Z5 twin reseed rc");
    for (int f = 0; f < 4; f++) {
        CHECK(nh3d_compute_particles_step_3d(ZDT, ZGX, ZGY, ZB) == 0, "Z5 twin step rc");
    }
    CHECK(nh3d_compute_particles_readback_3d(zret2, (uint64_t)(ZN * 4)) == ZN * 4, "Z5 twin readback rc");
    int ztd = 0;
    for (int k = 0; k < ZN * 4; k++) { if (zret[k] != zret2[k]) ztd++; }
    printf("[hdcheck] Z5 indirect-vs-mirror mismatches=%d twin-diff=%d\n", zod, ztd);
    CHECK(zod == 0, "Z5 indirect state EXACT vs CPU mirror (4 frames)");
    CHECK(ztd == 0, "Z5 indirect == direct-step state BYTE-IDENTICAL (twin equivalence)");
    CHECK(nh3d_error_gen() == zgen2, "Z5 error counter UNCHANGED (gate sanity - args creation clean)");

    // Z6. NEUTRALITY (the W5/Y7 shape): mesh frame A, part-4 ops BETWEEN the
    // renders, mesh frame B - A must be BYTE-IDENTICAL to B (the part-4 lane
    // leaves the render lane untouched; the render lane's own determinism was
    // pinned by V4/W5/X8/Y7, so a divergence here indicts the part-4 lane).
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "Z6 frameA draw rc");
    CHECK(nh_composite() == 0, "Z6 frameA composite");
    static uint8_t zfrA[W * H * 4];
    CHECK(nh_copy_pixels(zfrA, (size_t)(W * H * 4)) == 0, "Z6 frameA copy");
    CHECK(!(UPXC(zfrA, 32, 32, 0) == 6 && UPXC(zfrA, 32, 32, 1) == 3 && UPXC(zfrA, 32, 32, 2) == 3),
          "Z6 frameA center is quad content (non-vacuity)");
    CHECK(nh3d_compute_particles_seed_3d(zpos, zvel, ZN) == 0, "Z6 particle seed rc");
    CHECK(nh3d_compute_particles_step_indirect_3d(ZDT, ZGX, ZGY, ZB) == 0, "Z6 step-indirect rc");
    CHECK(nh3d_compute_particles_cover_3d() == 0, "Z6 cover rc");
    CHECK(nh3d_compute_particles_cover_view_render_3d(1) == 0, "Z6 cover-view rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "Z6 frameB draw rc");
    CHECK(nh_composite() == 0, "Z6 frameB composite");
    static uint8_t zfrB[W * H * 4];
    CHECK(nh_copy_pixels(zfrB, (size_t)(W * H * 4)) == 0, "Z6 frameB copy");
    int znd = 0;
    for (size_t k = 0; k < sizeof(zfrA); k++) { if (zfrA[k] != zfrB[k]) znd++; }
    printf("[hdcheck] Z6 neutrality framediff=%d\n", znd);
    CHECK(znd == 0, "Z6 render lane BYTE-IDENTICAL across part-4 ops (neutrality)");

    // Z7. terminal hygiene: the final error-counter snapshot must still equal
    // the Z0 baseline (the WHOLE part-4 section - creation + every dispatch +
    // every copy + every refusal - fired ZERO Path-A errors on the clean path).
    CHECK(nh3d_error_gen() == zgen0, "Z7 error counter STILL at the Z0 baseline (whole-section gate sanity)");

    // ========================================================================
    // SECTION SK (Arc C deepening part 5): GPU SKINNING CONSUMER. The R125
    // import-arc skinning bakes bone matrices and blends vertices on the CPU
    // (O(verts x joints) per frame); this section witnesses the GPU-compute
    // replacement: a palette kernel (poses*invbind -> bone-matrix palette,
    // mat4x4 storage) + a vertex-skin kernel (LBS blend) run as TWO compute
    // passes in ONE submit, and the skinned vertices are CONSUMED through the
    // mesh lane's stride-32 vertex layout via a Storage|VERTEX buffer bound as
    // a vertex buffer + DrawIndexed (zero readback, zero host-side blending per
    // frame). The witness: a two-bone chain deforming a quad strip ANIMATED
    // ACROSS FRAMES on the dyadic-exact schedule (identity / T(0.5,0.25,0) /
    // Ry(90-deg) - {0,+-1} and power-of-two entries keep every product/sum
    // exact, so the CPU mirror oracle is BIT-EXACT). Schedule: SK0 hygiene.
    // SK1 refusals: NULL-host core forms (setup/pose/readback/render), the
    //    pre-setup U2 forms (render/pose/readback BEFORE any successful setup -
    //    the lane is fresh here; the pre-SETUP forms are ALSO pinned by the
    //    separate "zpre" fresh-process run), the setup parameter battery (nv=0,
    //    ninv=0, ni=0, OOB index). Counter unchanged.
    // SK2 setup + pose F0 + readback EXACT oracle: [palette | skinned verts]
    //    matches the CPU mirror BIT-EXACTLY (identity pose: palette = invbind,
    //    skinned = input); probes pin representative elements; the counter
    //    UNCHANGED across the lazy creations + dispatch (gate sanity).
    // SK3 render frame 0 + the pixel census pin (lit=338 - the rasterization
    //    census of the compute-written vertex stream under the scale-only VP;
    //    non-vacuity) + the frame snapshot.
    // SK4 pose F1 (T-pose) + oracle EXACT + render + PIXEL MOTION (the frame
    //    differs from SK3's: changed=723 bytes - the deformation is visible
    //    through the consumption path; THE TEETH: a stale vout or a kernel
    //    that did not re-run would fail both the oracle and the diff).
    // SK5 pose F2 (Ry(90-deg)) + oracle EXACT - the MATRIX-MULTIPLY witness
    //    (the palette kernel's mat4 product is bit-exact against the CPU
    //    mirror on a rotation containing no representable-exact shortcuts).
    // SK6 determinism: re-setup + re-pose F2 -> readback diff=0 AND the re-
    //    rendered frame BYTE-IDENTICAL to SK5's (framediff=0).
    // SK7 NEUTRALITY (the W5/Z6 shape): mesh frame A, skin ops (pose F1 +
    //    render), mesh frame B - A == B BYTE-IDENTICAL (framediff=0) + non-
    //    vacuity (the skin lane leaves the render lane untouched).
    // SK8 terminal hygiene (the counter still at the SK0 baseline).
    // ========================================================================

    // SK0. hygiene: snapshot the error counter (the part-5 creation windows
    // must leave it untouched on the clean path) and re-assert the gi
    // passthrough.
    int skgen0 = nh3d_error_gen();
    nh_set_gi(1.0f);
    // The witness: a two-bone chain deforming a quad strip (6 verts: bottom
    // row y=0 x=-1,0,1 = v0,v1,v2; top row y=1 = v3,v4,v5; 12 indices = two
    // quads). Bones: v0/v3 -> bone0 w=1; v2/v5 -> bone1 w=1; v1/v4 (the seam)
    // -> 0.5/0.5 blend across bones 0/1. Inverse-binds: two identities.
    enum { SKNV = 6, SKNI = 12, SKNJ = 2 };
    static float skverts[SKNV * 8], skattrs[SKNV * 8];
    static float skinvbind[SKNJ * 16];
    static uint16_t skidx[SKNI];
    static const float skxs[3] = { -1.0f, 0.0f, 1.0f };
    for (int i = 0; i < SKNV; i++) {
        float x = skxs[i % 3], y = (i < 3) ? 0.0f : 1.0f;
        skverts[i * 8 + 0] = x; skverts[i * 8 + 1] = y; skverts[i * 8 + 2] = 0.0f;
        skverts[i * 8 + 3] = 0.0f; skverts[i * 8 + 4] = 0.0f; skverts[i * 8 + 5] = 1.0f;
        skverts[i * 8 + 6] = 0.0f; skverts[i * 8 + 7] = 0.0f;
        memset(skattrs + i * 8, 0, 8 * sizeof(float));
        if (i == 0 || i == 3) { skattrs[i * 8] = 1.0f; skattrs[i * 8 + 4] = 0.0f; }
        else if (i == 2 || i == 5) { skattrs[i * 8 + 1] = 1.0f; skattrs[i * 8 + 5] = 1.0f; }
        else { skattrs[i * 8] = 0.5f; skattrs[i * 8 + 1] = 0.5f; skattrs[i * 8 + 4] = 0.0f; skattrs[i * 8 + 5] = 1.0f; }
    }
    {
        const uint16_t sksix[SKNI] = { 0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4 };
        memcpy(skidx, sksix, sizeof(sksix));
        memset(skinvbind, 0, sizeof(skinvbind));
        skinvbind[0] = skinvbind[5] = skinvbind[10] = skinvbind[15] = 1.0f;
        skinvbind[16] = skinvbind[21] = skinvbind[26] = skinvbind[31] = 1.0f;
    }
    // Poses (column-major, element(row r, col c) = m[4*c + r]):
    // F0 = two identities; F1 = bone0 T(0.5,0.25,0) ([12]=0.5, [13]=0.25);
    // F2 = bone0 Ry(90-deg) (col0=(0,0,-1), col2=(1,0,0), m33=1).
    static float skpose[3][SKNJ * 16];
    for (int f = 0; f < 3; f++) memset(skpose[f], 0, sizeof(skpose[f]));
    for (int j = 0; j < SKNJ; j++) {
        skpose[0][j * 16 + 0] = skpose[0][j * 16 + 5] = skpose[0][j * 16 + 10] = skpose[0][j * 16 + 15] = 1.0f;
        skpose[1][j * 16 + 0] = skpose[1][j * 16 + 5] = skpose[1][j * 16 + 10] = skpose[1][j * 16 + 15] = 1.0f;
        skpose[2][j * 16 + 0] = skpose[2][j * 16 + 5] = skpose[2][j * 16 + 10] = skpose[2][j * 16 + 15] = 1.0f;
    }
    skpose[1][0 * 16 + 12] = 0.5f; skpose[1][0 * 16 + 13] = 0.25f;
    skpose[2][0 * 16 + 2] = -1.0f;
    skpose[2][0 * 16 + 8] = 1.0f;
    // The scale-only VP (clip.x = 0.4*x, clip.y = 0.4*y - 0.6, z pass) + the
    // flat orange color (the demo's witness camera - the census/diff pins below
    // were measured with exactly this pair).
    static float skvp[16], skcol[4];
    memset(skvp, 0, sizeof(skvp));
    skvp[0] = 0.4f; skvp[5] = 0.4f; skvp[10] = 1.0f; skvp[13] = -0.6f; skvp[15] = 1.0f;
    skcol[0] = 1.0f; skcol[1] = 0.5f; skcol[2] = 0.0f; skcol[3] = 1.0f;
    // PART 7: the light direction + Lambert floor for the SK renders. The
    // ambient is 1.0 - the flat-color degeneration (fs_skin: (1-1)*lam = 0,
    // albedo*1 = albedo, byte-exact) - so EVERY pre-part-7 pin below (census
    // 338, motion 417, framediff 0, oracle mismatches 0) reproduces EXACTLY
    // under the shaded stage + depth attachment (verified empirically: the
    // full-run values are unchanged).
    static float sklight[3] = { 0.0f, 0.0f, 1.0f };
    static float skamb = 1.0f;
    static float skret[SKNJ * 16 + SKNV * 8], skretd[SKNJ * 16 + SKNV * 8];

    // SK1. refusals: the NULL-host core forms + the pre-setup U2 forms + the
    // setup parameter battery. The counter must not move (no GPU work).
    int skgen1 = nh3d_error_gen();
    CHECK(nh3d_compute_skin_setup(NULL, skverts, SKNV, skattrs, skinvbind, SKNJ, skidx, SKNI) == 1, "SK1 NULL host setup refused (core)");
    CHECK(nh3d_compute_skin_pose(NULL, skpose[0], SKNJ) == 1, "SK1 NULL host pose refused (core)");
    CHECK(nh3d_compute_skin_readback(NULL, skret, sizeof(skret) / sizeof(float)) == 0, "SK1 NULL host readback refused (core)");
    CHECK(nh3d_compute_skin_render(NULL, skvp, skcol, sklight, skamb, 1) == 1, "SK1 NULL host render refused (core)");
    CHECK(nh3d_compute_skin_render_3d(skvp, skcol, sklight, skamb, 1) == 1, "SK1 skin render pre-setup refused (U2 form)");
    CHECK(nh3d_compute_skin_pose_3d(skpose[0], SKNJ) == 1, "SK1 skin pose pre-setup refused (U2 form)");
    CHECK(nh3d_compute_skin_readback_3d(skret, (uint64_t)(SKNJ * 16 + SKNV * 8)) == 0, "SK1 skin readback pre-setup refused (U2 form)");
    CHECK(nh3d_compute_skin_setup_3d(skverts, 0, skattrs, skinvbind, SKNJ, skidx, SKNI) == 1, "SK1 setup nv=0 refused");
    CHECK(nh3d_compute_skin_setup_3d(skverts, SKNV, skattrs, skinvbind, 0, skidx, SKNI) == 1, "SK1 setup ninv=0 refused");
    CHECK(nh3d_compute_skin_setup_3d(skverts, SKNV, skattrs, skinvbind, SKNJ, skidx, 0) == 1, "SK1 setup ni=0 refused");
    {
        static uint16_t skooi[SKNI];
        memcpy(skooi, skidx, sizeof(skooi));
        skooi[0] = 99u;   // OOB index (>= SKNV): the load-bearing CPU guard
        CHECK(nh3d_compute_skin_setup_3d(skverts, SKNV, skattrs, skinvbind, SKNJ, skooi, SKNI) == 1, "SK1 setup OOB index refused");
    }
    CHECK(nh3d_error_gen() == skgen1, "SK1 refusals left the counter unchanged");

    // SK2. setup + pose F0 + readback EXACT oracle. The lazy gated creations
    // happen HERE (both compute lanes + the buffers); the counter must stay put
    // across them (gate sanity). Oracle: palette = invbind (identity pose) and
    // skinned = input - BIT-EXACT (element-wise, never a folded hash).
    int skgen2 = nh3d_error_gen();
    CHECK(nh3d_compute_skin_setup_3d(skverts, SKNV, skattrs, skinvbind, SKNJ, skidx, SKNI) == 0, "SK2 setup rc");
    CHECK(nh3d_compute_skin_pose_3d(skpose[0], SKNJ) == 0, "SK2 pose F0 rc");
    CHECK(nh3d_error_gen() == skgen2, "SK2 pose error counter UNCHANGED (clean creation - gate sanity)");
    uint64_t sktot = (uint64_t)(SKNJ * 16 + SKNV * 8);
    CHECK(nh3d_compute_skin_readback_3d(skret, sktot) == (int)sktot, "SK2 readback count");
    int skmis = 0;
    for (uint64_t i = 0; i < (uint64_t)SKNJ * 16; i++) { if (skret[i] != skinvbind[i]) skmis++; }
    for (uint64_t i = 0; i < (uint64_t)SKNV * 8; i++) { if (skret[(uint64_t)SKNJ * 16 + i] != skverts[i]) skmis++; }
    printf("[hdcheck] SK2 frame0 oracle mismatches=%d\n", skmis);
    CHECK(skmis == 0, "SK2 frame0 oracle EXACT (palette=invbind, skinned=input; bit-exact)");
    CHECK(skret[0] == 1.0f && skret[12] == 0.0f, "SK2 palette probes (identity)");
    CHECK(skret[(uint64_t)SKNJ * 16] == -1.0f && skret[(uint64_t)SKNJ * 16 + 1] == 0.0f, "SK2 vert0 probes (passthrough)");

    // SK3. render frame 0 + the census pin. clear_first=1 (the standing clear
    // + the black light target for the fs_comp pure passthrough); composite +
    // copy; the orange census (BGRA: B<60, 100<G<160, R>200, A>200).
    CHECK(nh3d_compute_skin_render_3d(skvp, skcol, sklight, skamb, 1) == 0, "SK3 render frame0 rc");
    CHECK(nh_composite() == 0, "SK3 composite");
    static uint8_t skfr0[W * H * 4];
    CHECK(nh_copy_pixels(skfr0, (size_t)(W * H * 4)) == 0, "SK3 copy");
    int skl0 = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            const uint8_t *p = skfr0 + ((size_t)py * W + px) * 4;
            if (p[2] > 200 && p[1] > 100 && p[1] < 160 && p[0] < 60 && p[3] > 200) skl0++;
        }
    }
    printf("[hdcheck] SK3 lit=%d\n", skl0);
    CHECK(skl0 > 100, "SK3 frame0 non-vacuous (strip visible through the compute-written vertex buffer)");
    // Census pin (measured-then-pinned; EQUALS the compute-demo's 338 - the
    // same geometry/VP/frame size rasterize identically through the
    // consumption path).
    CHECK(skl0 == 338, "SK3 lit census EXACT (338: equals the compute-demo census)");

    // SK4. pose F1 (T-pose) + oracle EXACT + render + PIXEL MOTION. The CPU
    // mirror recomputes palette = pose*invbind and the LBS blend (column-major
    // mat4 multiply; the dyadic schedule keeps every product/sum exact).
    CHECK(nh3d_compute_skin_pose_3d(skpose[1], SKNJ) == 0, "SK4 pose F1 rc");
    CHECK(nh3d_compute_skin_readback_3d(skret, sktot) == (int)sktot, "SK4 readback count");
    {
        static float skmp[SKNJ * 16], skmir[SKNV * 8];
        for (int j = 0; j < SKNJ; j++) {
            for (int r = 0; r < 4; r++) {
                for (int c = 0; c < 4; c++) {
                    float s = 0.0f;
                    for (int k = 0; k < 4; k++) s += skpose[1][4 * k + r + j * 16] * skinvbind[4 * c + k + j * 16];
                    skmp[j * 16 + 4 * c + r] = s;
                }
            }
        }
        for (int i = 0; i < SKNV; i++) {
            float px = skverts[i * 8], py = skverts[i * 8 + 1], pz = skverts[i * 8 + 2];
            float nx = skverts[i * 8 + 3], ny = skverts[i * 8 + 4], nz = skverts[i * 8 + 5];
            float ax = 0, ay = 0, az = 0, bx = 0, by = 0, bz = 0;
            for (int k = 0; k < 4; k++) {
                float w = skattrs[i * 8 + k];
                uint32_t b = (uint32_t)skattrs[i * 8 + 4 + k];
                if (w != 0.0f && b < (uint32_t)SKNJ) {
                    const float *m = skmp + b * 16;
                    ax += w * (m[0] * px + m[4] * py + m[8] * pz + m[12]);
                    ay += w * (m[1] * px + m[5] * py + m[9] * pz + m[13]);
                    az += w * (m[2] * px + m[6] * py + m[10] * pz + m[14]);
                    bx += w * (m[0] * nx + m[4] * ny + m[8] * nz);
                    by += w * (m[1] * nx + m[5] * ny + m[9] * nz);
                    bz += w * (m[2] * nx + m[6] * ny + m[10] * nz);
                }
            }
            skmir[i * 8] = ax; skmir[i * 8 + 1] = ay; skmir[i * 8 + 2] = az;
            skmir[i * 8 + 3] = bx; skmir[i * 8 + 4] = by; skmir[i * 8 + 5] = bz;
            skmir[i * 8 + 6] = skverts[i * 8 + 6]; skmir[i * 8 + 7] = skverts[i * 8 + 7];
        }
        int skm1 = 0;
        for (int j = 0; j < SKNJ; j++)
            for (int e = 0; e < 16; e++)
                if (skret[j * 16 + e] != skmp[j * 16 + e]) skm1++;
        for (int i = 0; i < SKNV * 8; i++)
            if (skret[(uint64_t)SKNJ * 16 + i] != skmir[i]) skm1++;
        printf("[hdcheck] SK4 frame1 oracle mismatches=%d\n", skm1);
        CHECK(skm1 == 0, "SK4 frame1 oracle EXACT (T-pose; palette + LBS blend bit-exact vs CPU mirror)");
    }
    CHECK(nh3d_compute_skin_render_3d(skvp, skcol, sklight, skamb, 1) == 0, "SK4 render frame1 rc");
    CHECK(nh_composite() == 0, "SK4 composite");
    static uint8_t skfr1[W * H * 4];
    CHECK(nh_copy_pixels(skfr1, (size_t)(W * H * 4)) == 0, "SK4 copy");
    int skmd = 0;
    for (size_t k = 0; k < sizeof(skfr0); k++) { if (skfr0[k] != skfr1[k]) skmd++; }
    printf("[hdcheck] SK4 changed=%d\n", skmd);
    // Motion pin (measured-then-pinned; EQUALS the compute-demo's 417 - the
    // first joint measurement of 723 was caught by this pin against a DEMO-side
    // attr-slot construction bug (weight slot 1 paired with bone slot 0 sent
    // v2/v5 riding the translated bone); the corrected value below is the one
    // both suites now pin).
    CHECK(skmd == 417, "SK4 frame differs from SK3 EXACT (417 bytes: the T-pose deformation is pixel-visible - equals the compute-demo motion)");

    // SK5. pose F2 (Ry(90-deg)) + oracle EXACT - the MATRIX-MULTIPLY witness.
    CHECK(nh3d_compute_skin_pose_3d(skpose[2], SKNJ) == 0, "SK5 pose F2 rc");
    CHECK(nh3d_compute_skin_readback_3d(skret, sktot) == (int)sktot, "SK5 readback count");
    {
        static float skmp[SKNJ * 16], skmir[SKNV * 8];
        for (int j = 0; j < SKNJ; j++) {
            for (int r = 0; r < 4; r++) {
                for (int c = 0; c < 4; c++) {
                    float s = 0.0f;
                    for (int k = 0; k < 4; k++) s += skpose[2][4 * k + r + j * 16] * skinvbind[4 * c + k + j * 16];
                    skmp[j * 16 + 4 * c + r] = s;
                }
            }
        }
        for (int i = 0; i < SKNV; i++) {
            float px = skverts[i * 8], py = skverts[i * 8 + 1], pz = skverts[i * 8 + 2];
            float nx = skverts[i * 8 + 3], ny = skverts[i * 8 + 4], nz = skverts[i * 8 + 5];
            float ax = 0, ay = 0, az = 0, bx = 0, by = 0, bz = 0;
            for (int k = 0; k < 4; k++) {
                float w = skattrs[i * 8 + k];
                uint32_t b = (uint32_t)skattrs[i * 8 + 4 + k];
                if (w != 0.0f && b < (uint32_t)SKNJ) {
                    const float *m = skmp + b * 16;
                    ax += w * (m[0] * px + m[4] * py + m[8] * pz + m[12]);
                    ay += w * (m[1] * px + m[5] * py + m[9] * pz + m[13]);
                    az += w * (m[2] * px + m[6] * py + m[10] * pz + m[14]);
                    bx += w * (m[0] * nx + m[4] * ny + m[8] * nz);
                    by += w * (m[1] * nx + m[5] * ny + m[9] * nz);
                    bz += w * (m[2] * nx + m[6] * ny + m[10] * nz);
                }
            }
            skmir[i * 8] = ax; skmir[i * 8 + 1] = ay; skmir[i * 8 + 2] = az;
            skmir[i * 8 + 3] = bx; skmir[i * 8 + 4] = by; skmir[i * 8 + 5] = bz;
            skmir[i * 8 + 6] = skverts[i * 8 + 6]; skmir[i * 8 + 7] = skverts[i * 8 + 7];
        }
        int skm2 = 0;
        for (int j = 0; j < SKNJ; j++)
            for (int e = 0; e < 16; e++)
                if (skret[j * 16 + e] != skmp[j * 16 + e]) skm2++;
        for (int i = 0; i < SKNV * 8; i++)
            if (skret[(uint64_t)SKNJ * 16 + i] != skmir[i]) skm2++;
        printf("[hdcheck] SK5 frame2 oracle mismatches=%d\n", skm2);
        CHECK(skm2 == 0, "SK5 frame2 oracle EXACT (Ry(90-deg): the palette mat4 product is bit-exact vs the CPU mirror)");
    }
    static float skret2[SKNJ * 16 + SKNV * 8];
    memcpy(skret2, skret, sizeof(skret2));

    // SK6. determinism: re-setup + re-pose F2 -> readback diff=0 AND the re-
    // rendered frame determinism (twin renders of the same state byte-identical).
    CHECK(nh3d_compute_skin_setup_3d(skverts, SKNV, skattrs, skinvbind, SKNJ, skidx, SKNI) == 0, "SK6 re-setup rc");
    CHECK(nh3d_compute_skin_pose_3d(skpose[2], SKNJ) == 0, "SK6 re-pose rc");
    CHECK(nh3d_compute_skin_readback_3d(skretd, sktot) == (int)sktot, "SK6 readback count");
    int skdd = 0;
    for (uint64_t i = 0; i < sktot; i++) { if (skretd[i] != skret2[i]) skdd++; }
    printf("[hdcheck] SK6 determinism diff=%d\n", skdd);
    CHECK(skdd == 0, "SK6 state determinism diff=0 (re-setup + re-pose reproduce the frame EXACTLY)");
    CHECK(nh3d_compute_skin_render_3d(skvp, skcol, sklight, skamb, 1) == 0, "SK6 re-render rc");
    CHECK(nh_composite() == 0, "SK6 composite");
    static uint8_t skfr2[W * H * 4];
    CHECK(nh_copy_pixels(skfr2, (size_t)(W * H * 4)) == 0, "SK6 copy");
    // SK5's frame was NOT snapshotted (SK4's was); compare the re-render
    // against a THIRD render of the same state instead (render determinism).
    CHECK(nh3d_compute_skin_render_3d(skvp, skcol, sklight, skamb, 1) == 0, "SK6 twin render rc");
    CHECK(nh_composite() == 0, "SK6 twin composite");
    static uint8_t skfr2b[W * H * 4];
    CHECK(nh_copy_pixels(skfr2b, (size_t)(W * H * 4)) == 0, "SK6 twin copy");
    int skrd = 0;
    for (size_t k = 0; k < sizeof(skfr2); k++) { if (skfr2[k] != skfr2b[k]) skrd++; }
    printf("[hdcheck] SK6 render determinism framediff=%d\n", skrd);
    CHECK(skrd == 0, "SK6 render determinism framediff=0 (twin renders byte-identical)");

    // SK7. NEUTRALITY (the W5/Z6 shape): mesh frame A, skin ops BETWEEN the
    // renders, mesh frame B - A must be BYTE-IDENTICAL to B (the skin lane
    // leaves the render lane untouched; the render lane's own determinism was
    // pinned by V4/W5/X8/Y7/Z6, so a divergence here indicts the part-5 lane).
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "SK7 frameA draw rc");
    CHECK(nh_composite() == 0, "SK7 frameA composite");
    static uint8_t skfrA[W * H * 4];
    CHECK(nh_copy_pixels(skfrA, (size_t)(W * H * 4)) == 0, "SK7 frameA copy");
    CHECK(!(UPXC(skfrA, 32, 32, 0) == 6 && UPXC(skfrA, 32, 32, 1) == 3 && UPXC(skfrA, 32, 32, 2) == 3),
          "SK7 frameA center is quad content (non-vacuity)");
    CHECK(nh3d_compute_skin_pose_3d(skpose[1], SKNJ) == 0, "SK7 skin pose rc");
    CHECK(nh3d_compute_skin_render_3d(skvp, skcol, sklight, skamb, 1) == 0, "SK7 skin render rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "SK7 frameB draw rc");
    CHECK(nh_composite() == 0, "SK7 frameB composite");
    static uint8_t skfrB[W * H * 4];
    CHECK(nh_copy_pixels(skfrB, (size_t)(W * H * 4)) == 0, "SK7 frameB copy");
    int sknd = 0;
    for (size_t k = 0; k < sizeof(skfrA); k++) { if (skfrA[k] != skfrB[k]) sknd++; }
    printf("[hdcheck] SK7 neutrality framediff=%d\n", sknd);
    CHECK(sknd == 0, "SK7 render lane BYTE-IDENTICAL across skin ops (neutrality)");

    // SK8. terminal hygiene: the final error-counter snapshot must still equal
    // the SK0 baseline (the WHOLE part-5 section - creation + every dispatch +
    // every copy + every refusal - fired ZERO Path-A errors on the clean path).
    CHECK(nh3d_error_gen() == skgen0, "SK8 error counter STILL at the SK0 baseline (whole-section gate sanity)");

    // ========================================================================
    // SECTION SL (Arc C deepening part 7): SHADED SKINNING + DEPTH INTEGRATION.
    // Runs LAST (R101-R130 neutrality convention). The R130 lane landed with an
    // UNSHADED flat-color fragment stage and NO depth attachment; this section
    // witnesses the part-7 landing: fs_skin applies the mesh lane's Lambert
    // composition (albedo * (ambient + (1-ambient) * max(dot(normalize(nrm),
    // light), 0))) on the compute-sketched normal, and the render pass carries
    // the standing depth-stencil attachment (the module's Depth32Float texture;
    // write + Less + stencil disabled) so skinned geometry occludes AND is
    // occluded by mesh-lane draws in the shared depth buffer.
    // Schedule: SL0 hygiene. SL1 SHADING ORACLES: a two-quad strip (LEFT normal
    //    (0,0,1) rides bone0, RIGHT normal (1,0,0) rides bone1 - both unit +
    //    axis-aligned, so every dot against the light (0,0,1) is EXACTLY {-1,0,1}
    //    and normalize is exact under ANY lowering - the part-7 probe record)
    //    renders at ambient 0.25 + albedo (1.0,0.6,0.2): F0 identity -> LEFT
    //    LIT (255,153,51) + RIGHT UNLIT (64,38,13) - one frame witnessing BOTH
    //    responses across normals, every byte EXACT (UNORM round-to-nearest:
    //    63.75 -> 64, probe-confirmed); F1 bone0 = Rx(45-deg) -> the left
    //    normal rotates to (0,-0.70710677,0.70710677) whose dot with itself is
    //    EXACTLY 1.0 in f32 (0.70710677^2 rounds to 0.5) -> normalize exact ->
    //    lam = 0.70710677 -> factor 0.78033008 -> bytes (199,119,40), robust
    //    to +-2 ulp of factor noise (every channel >= 0.2 from a rounding
    //    boundary); the frame DIFFERS from F0 (pose-driven lighting response)
    //    while the right quad stays put. SL2 DEPTH WITNESS: re-setup at the
    //    dyadic z planes (strip z=0.5 -> depth 0.5 EXACT; static mesh-lane
    //    quad z=0.25 -> depth 0.25 EXACT - the probe-measured convention: the
    //    depth-buffer value equals clip_z/w DIRECTLY, visible range [0,1]);
    //    static FIRST (clear), strip SECOND (load) -> the overlap keeps the
    //    STATIC color (self-referential oracle: the strip's fragments fail
    //    Less against 0.25) + the depth readback pins 0.25/0.5/1.0 EXACTLY at
    //    three probes. THE TEETH: dropping the depth attachment lets the strip
    //    overwrite the overlap (the center probe fires) AND the overlap depth
    //    reads 0.5 instead of 0.25 (the readback pin fires). SL3 refusal
    //    battery (NULL/non-finite light, non-finite ambient, wrong lengths,
    //    clear_first=2 -> rc 1, counter unchanged). SL4 NEUTRALITY (the SK7
    //    shape): mesh frame A, shaded skin ops, mesh frame B -> framediff=0.
    // SL5 terminal hygiene (counter at the SL0 baseline).
    // ========================================================================

    // SL0. hygiene: counter baseline + gi passthrough re-asserted.
    int slgen0 = nh3d_error_gen();
    nh_set_gi(1.0f);
    // The part-7 witness geometry: TWO quads (8 verts, perimeter order BL,BR,TR,TL
    // per quad - the part-7 probe caught that a non-perimeter vertex order tiles
    // WRONG: indices (0,1,2)+(0,2,3) over a BL,BR,TL,TR order produce OVERLAPPING
    // triangles, not a rectangle). LEFT: x [-1.4,-0.6], normal (0,0,1), bone0.
    // RIGHT: x [0.6,1.4], normal (1,0,0), bone1. SL1 fills z = 0.4 (the Rx45
    // pose maps z' = 0.7071*(y+z) in [0.283,0.99] - fully inside the probe-
    // measured visible range [0,1]; at z=0.5 the top edge would reach 1.06 and
    // CLIP); SL2 re-fills z = 0.5 (its dyadic depth plane). Inverse-binds: two
    // identities.
    enum { SLNV = 8, SLNI = 12, SLNJ = 2 };
    static float slverts[SLNV * 8], slattrs[SLNV * 8];
    static float slinvbind[SLNJ * 16];
    static uint16_t slidx[SLNI];
    {
        static const float slxs[2][2] = { { -1.4f, -0.6f }, { 0.6f, 1.4f } };
        for (int q = 0; q < 2; q++) {
            for (int p = 0; p < 4; p++) {   // PERIMETER order: BL,BR,TR,TL
                                            // (the part-7 probe lesson: indices
                                            // (0,1,2)+(0,2,3) over a NON-perimeter
                                            // order tile WRONG - overlapping
                                            // triangles with an uncovered center)
                int vi = q * 4 + p;
                int cx = (p == 1 || p == 2) ? 1 : 0;   // x selector
                int ry = (p >= 2) ? 1 : 0;             // y selector
                    slverts[vi * 8 + 0] = slxs[q][cx];
                    slverts[vi * 8 + 1] = (float)ry;
                    slverts[vi * 8 + 2] = 0.4f;              // z (SL1: Rx45-safe)
                    if (q == 0) { slverts[vi * 8 + 3] = 0.0f; slverts[vi * 8 + 4] = 0.0f; slverts[vi * 8 + 5] = 1.0f; }
                    else        { slverts[vi * 8 + 3] = 1.0f; slverts[vi * 8 + 4] = 0.0f; slverts[vi * 8 + 5] = 0.0f; }
                    slverts[vi * 8 + 6] = 0.0f;
                    slverts[vi * 8 + 7] = 0.0f;
                    memset(slattrs + vi * 8, 0, 8 * sizeof(float));
                    if (q == 0) { slattrs[vi * 8] = 1.0f;     slattrs[vi * 8 + 4] = 0.0f; }   // bone0 w=1
                    else        { slattrs[vi * 8 + 1] = 1.0f; slattrs[vi * 8 + 5] = 1.0f; }   // bone1 w=1
            }
        }
        const uint16_t slsix[2][6] = { { 0, 1, 2, 0, 2, 3 }, { 4, 5, 6, 4, 6, 7 } };
        for (int q = 0; q < 2; q++) memcpy(slidx + q * 6, slsix[q], 6 * sizeof(uint16_t));
        memset(slinvbind, 0, sizeof(slinvbind));
        slinvbind[0] = slinvbind[5] = slinvbind[10] = slinvbind[15] = 1.0f;
        slinvbind[16] = slinvbind[21] = slinvbind[26] = slinvbind[31] = 1.0f;
    }
    // Poses: F0 = two identities; F1 = bone0 Rx(45-deg) (col1=(0,c,s), col2=(0,-s,c)
    // with c=s=0.70710678f - the left normal (0,0,1) -> col2 = (0,-s,c), whose
    // self-dot is EXACTLY 1.0 in f32: 0.70710677^2 rounds to 0.5, 0.5+0.5 = 1.0).
    static float slpose[2][SLNJ * 16];
    for (int f = 0; f < 2; f++) memset(slpose[f], 0, sizeof(slpose[f]));
    for (int j = 0; j < SLNJ; j++) {
        slpose[0][j * 16 + 0] = slpose[0][j * 16 + 5] = slpose[0][j * 16 + 10] = slpose[0][j * 16 + 15] = 1.0f;
        slpose[1][j * 16 + 0] = slpose[1][j * 16 + 5] = slpose[1][j * 16 + 10] = slpose[1][j * 16 + 15] = 1.0f;
    }
    slpose[1][0 * 16 + 5] = 0.70710678f;   // Rx(45): col1 y-component = cos
    slpose[1][0 * 16 + 6] = 0.70710678f;   // col1 z-component = sin
    slpose[1][0 * 16 + 9] = -0.70710678f;  // col2 y-component = -sin
    slpose[1][0 * 16 + 10] = 0.70710678f;  // col2 z-component = cos
    // The shading params: light (0,0,1) (unit + axis-aligned), ambient 0.25
    // (dyadic), albedo (1.0,0.6,0.2,1.0). Expected bytes (UNORM round-to-
    // nearest, probe-confirmed): LIT factor 1.0 -> (255,153,51); UNLIT factor
    // 0.25 -> (round 63.75, round 38.25, round 12.75) = (64,38,13); Rx45
    // factor 0.25+0.75*0.70710677 = 0.78033008 -> (round 198.98, round 119.39,
    // round 39.80) = (199,119,40).
    static float sllight[3] = { 0.0f, 0.0f, 1.0f };
    static float slamb = 0.25f;
    static float slalb[4] = { 1.0f, 0.6f, 0.2f, 1.0f };
    // The render VP: the SK scale-only convention (clip.x = 0.4x, clip.y =
    // 0.4y - 0.6, z pass-through -> the strip's depth = 0.5 exactly).
    static float slvp[16];
    memset(slvp, 0, sizeof(slvp));
    slvp[0] = 0.4f; slvp[5] = 0.4f; slvp[10] = 1.0f; slvp[13] = -0.6f; slvp[15] = 1.0f;
    static float slret[SLNJ * 16 + SLNV * 8];

    // SL1a. setup + F0 + the two-quad shading oracle (EXACT bytes).
    CHECK(nh3d_compute_skin_setup_3d(slverts, SLNV, slattrs, slinvbind, SLNJ, slidx, SLNI) == 0, "SL1 setup rc");
    CHECK(nh3d_compute_skin_pose_3d(slpose[0], SLNJ) == 0, "SL1 pose F0 rc");
    CHECK(nh3d_compute_skin_render_3d(slvp, slalb, sllight, slamb, 1) == 0, "SL1 render F0 rc");
    CHECK(nh_composite() == 0, "SL1 composite F0");
    static uint8_t slfr0[W * H * 4];
    CHECK(nh_copy_pixels(slfr0, (size_t)(W * H * 4)) == 0, "SL1 copy F0");
    // Probe pixels (interior of each quad, away from edges): LEFT (22,45),
    // RIGHT (44,45). Footprints: LEFT clip.x [-0.56,-0.24] -> px [14,24),
    // clip.y [-0.6,-0.2] -> py [38,51); RIGHT px [40,50).
    #define SLUPXC(fr, x, y, c) ((fr)[((size_t)(y) * W + (x)) * 4 + (c)])
    printf("[hdcheck] SL1 F0 left=(%u,%u,%u) right=(%u,%u,%u)\n",
           (unsigned)SLUPXC(slfr0, 22, 45, 2), (unsigned)SLUPXC(slfr0, 22, 45, 1), (unsigned)SLUPXC(slfr0, 22, 45, 0),
           (unsigned)SLUPXC(slfr0, 44, 45, 2), (unsigned)SLUPXC(slfr0, 44, 45, 1), (unsigned)SLUPXC(slfr0, 44, 45, 0));
    CHECK(SLUPXC(slfr0, 22, 45, 2) == 255 && SLUPXC(slfr0, 22, 45, 1) == 153 && SLUPXC(slfr0, 22, 45, 0) == 51,
          "SL1 F0 left quad LIT EXACT (255,153,51 = albedo*(0.25+0.75*1.0); bit-exact oracle)");
    CHECK(SLUPXC(slfr0, 44, 45, 2) == 64 && SLUPXC(slfr0, 44, 45, 1) == 38 && SLUPXC(slfr0, 44, 45, 0) == 13,
          "SL1 F0 right quad UNLIT EXACT (64,38,13 = albedo*0.25; UNORM round-to-nearest 63.75->64)");
    // Non-vacuity: the two quads shade DIFFERENTLY in the same frame (the
    // lighting response differs across normals - the witness's core claim).
    CHECK(!(SLUPXC(slfr0, 22, 45, 2) == SLUPXC(slfr0, 44, 45, 2)), "SL1 F0 quads differ (non-vacuous)");

    // SL1b. F1 (bone0 Rx45) + the pose-response oracle + the frame diff.
    CHECK(nh3d_compute_skin_pose_3d(slpose[1], SLNJ) == 0, "SL1 pose F1 rc");
    // Readback oracle: the left verts' normals rotated EXACTLY to (0,-s,c) and
    // the right verts' stayed (1,0,0) - element-wise probes (never folded).
    CHECK(nh3d_compute_skin_readback_3d(slret, (uint64_t)(SLNJ * 16 + SLNV * 8)) == (int)(SLNJ * 16 + SLNV * 8), "SL1 readback count");
    {
        const float *vl = slret + (uint64_t)SLNJ * 16;   // vertex stream base
        // v0 (left BL) normal slot: (0, -0.70710678, 0.70710678) - the Rx45
        // image of (0,0,1); the f32 entries are EXACTLY the pose's col2 (the
        // linear part times a unit axis vector picks the column verbatim).
        CHECK(vl[0 * 8 + 3] == 0.0f && vl[0 * 8 + 4] == -0.70710678f && vl[0 * 8 + 5] == 0.70710678f,
              "SL1 F1 left normal EXACT (Rx45 image of (0,0,1))");
        // v4 (right BL) normal slot: (1,0,0) unchanged (bone1 = identity).
        CHECK(vl[4 * 8 + 3] == 1.0f && vl[4 * 8 + 4] == 0.0f && vl[4 * 8 + 5] == 0.0f,
              "SL1 F1 right normal UNCHANGED (bone1 identity)");
    }
    CHECK(nh3d_compute_skin_render_3d(slvp, slalb, sllight, slamb, 1) == 0, "SL1 render F1 rc");
    CHECK(nh_composite() == 0, "SL1 composite F1");
    static uint8_t slfr1[W * H * 4];
    CHECK(nh_copy_pixels(slfr1, (size_t)(W * H * 4)) == 0, "SL1 copy F1");
    // The left quad at F1 (z=0.4): y' = c*y - s*0.4 in [-0.283,0.424] ->
    // clip.y [-0.713,-0.430] -> py [46,55); x unchanged -> px [14,24). Probe (20,50):
    // expected (199,119,40) - lam = 0.70710677 EXACT (the self-dot is exactly
    // 1.0 in f32), factor 0.78033008, every channel >= 0.2 from a rounding
    // boundary (robust to the measured 1-ulp normalize exposure).
    printf("[hdcheck] SL1 F1 left=(%u,%u,%u) right=(%u,%u,%u)\n",
           (unsigned)SLUPXC(slfr1, 20, 50, 2), (unsigned)SLUPXC(slfr1, 20, 50, 1), (unsigned)SLUPXC(slfr1, 20, 50, 0),
           (unsigned)SLUPXC(slfr1, 44, 45, 2), (unsigned)SLUPXC(slfr1, 44, 45, 1), (unsigned)SLUPXC(slfr1, 44, 45, 0));
    CHECK(SLUPXC(slfr1, 20, 50, 2) == 199 && SLUPXC(slfr1, 20, 50, 1) == 119 && SLUPXC(slfr1, 20, 50, 0) == 40,
          "SL1 F1 left quad Rx45 INTERMEDIATE EXACT (199,119,40 = albedo*0.78033008; lam exact via the f32 self-dot = 1.0)");
    CHECK(SLUPXC(slfr1, 44, 45, 2) == 64 && SLUPXC(slfr1, 44, 45, 1) == 38 && SLUPXC(slfr1, 44, 45, 0) == 13,
          "SL1 F1 right quad UNCHANGED (bone1 identity - the pose moved only bone0's quad)");
    // Frame diff F0 -> F1: the left quad's region changed (lit -> intermediate
    // + the Rx45 compression shift) - the lighting response differs across POSES.
    int sldiff = 0;
    for (size_t k = 0; k < sizeof(slfr0); k++) { if (slfr0[k] != slfr1[k]) sldiff++; }
    printf("[hdcheck] SL1 F0->F1 changed=%d\n", sldiff);
    CHECK(sldiff > 0, "SL1 frame differs across poses (pose-driven lighting response - non-vacuous)");

    // SL2. DEPTH WITNESS: re-setup at the dyadic z planes + the static-quad
    // occlusion. Strip z=0.5 (depth 0.5 EXACT); static mesh-lane quad z=0.25
    // (depth 0.25 EXACT - the probe-measured convention: depth = clip_z/w,
    // visible range [0,1]). Static FIRST (clear=1), strip SECOND (clear=0):
    // the overlap keeps the STATIC color (the strip fails Less against 0.25)
    // and the depth readback pins 0.25/0.5/1.0 at three probes.
    // Re-setup: the same two-quad geometry but z=0.5 (already) + identity
    // pose (F0) so both quads shade deterministically; the static quad covers
    // the LEFT quad's footprint: world x [-1.5,-0.5], y [0,1] -> clip.x
    // [-0.6,-0.2] -> px [13,25) - the left quad (px [14,24)) sits INSIDE it;
    // the RIGHT quad (px [40,49)) stays OUTSIDE (the strip-only witness).
    for (int vi = 0; vi < SLNV; vi++) slverts[vi * 8 + 2] = 0.5f;   // SL2: dyadic depth plane
    CHECK(nh3d_compute_skin_setup_3d(slverts, SLNV, slattrs, slinvbind, SLNJ, slidx, SLNI) == 0, "SL2 re-setup rc");
    CHECK(nh3d_compute_skin_pose_3d(slpose[0], SLNJ) == 0, "SL2 pose rc");
    // The static quad (mesh lane, stride-32 layout: pos3 nrm3 uv2; normal
    // (0,0,1), uv (0,0) - the atlas tile content is IRRELEVANT: the oracle is
    // self-referential (snapshot-compare)). Light/ambient mirror the SK7 draw.
    {
        static float slqv[4 * 8];
        static uint16_t sqi[6];
        static uint64_t slvo[1] = { 0 }, slvn[1] = { 4 }, slio[1] = { 0 }, slin[1] = { 6 };
        memset(slqv, 0, sizeof(slqv));
        static const float sqxy[4][2] = { { -1.5f, 0.0f }, { -0.5f, 0.0f }, { -0.5f, 1.0f }, { -1.5f, 1.0f } };
        for (int k = 0; k < 4; k++) {
            slqv[k * 8 + 0] = sqxy[k][0];
            slqv[k * 8 + 1] = sqxy[k][1];
            slqv[k * 8 + 2] = 0.25f;               // z=0.25 -> depth 0.25 EXACT
            slqv[k * 8 + 5] = 1.0f;                // normal (0,0,1)
        }
        const uint16_t sqsix[6] = { 0, 1, 2, 0, 2, 3 };
        memcpy(sqi, sqsix, sizeof(sqsix));
        // Static FIRST (clear=1: scene + depth cleared; the quad writes 0.25).
        CHECK(nh3d_draw_mesh_list_3d(slqv, 4, sqi, 6, slvo, slvn, slio, slin, 1, slvp, sllight, 0.25f, 1) == 0, "SL2 static draw rc");
        CHECK(nh_composite() == 0, "SL2 static composite");
        static uint8_t slpre[W * H * 4];
        CHECK(nh_copy_pixels(slpre, (size_t)(W * H * 4)) == 0, "SL2 pre-strip copy");
        // Strip SECOND (clear=0: loads color + depth; the strip's 0.5 fails
        // Less against the static 0.25 in the overlap -> REJECTED there).
        CHECK(nh3d_compute_skin_render_3d(slvp, slalb, sllight, slamb, 0) == 0, "SL2 strip draw rc");
        CHECK(nh_composite() == 0, "SL2 strip composite");
        static uint8_t slpost[W * H * 4];
        CHECK(nh_copy_pixels(slpost, (size_t)(W * H * 4)) == 0, "SL2 post-strip copy");
        // Overlap probe (32... the static quad covers px [12,25) x py [38,51);
        // the left quad px [14,24) - probe (18,45) INSIDE both): the strip must
        // NOT overwrite -> post == pre (self-referential oracle).
        CHECK(SLUPXC(slpost, 18, 45, 0) == SLUPXC(slpre, 18, 45, 0)
              && SLUPXC(slpost, 18, 45, 1) == SLUPXC(slpre, 18, 45, 1)
              && SLUPXC(slpost, 18, 45, 2) == SLUPXC(slpre, 18, 45, 2),
              "SL2 overlap keeps the STATIC quad (the strip's depth 0.5 fails Less against 0.25 - THE TEETH: drop the depth attachment and the strip overwrites here)");
        // Strip-only probe: the RIGHT quad (px [40,50)) is OUTSIDE the static
        // footprint -> drawn fresh (cleared background before, shaded quad
        // after). The right quad's normal is (1,0,0) under light (0,0,1) ->
        // lam = 0 -> UNLIT (64,38,13) at the F0 identity pose.
        CHECK(SLUPXC(slpost, 44, 45, 2) == 64 && SLUPXC(slpost, 44, 45, 1) == 38 && SLUPXC(slpost, 44, 45, 0) == 13,
              "SL2 strip-only region drawn (right quad UNLIT 64,38,13 - the depth 0.5 passes against cleared 1.0)");
        CHECK(!(SLUPXC(slpost, 44, 45, 2) == SLUPXC(slpre, 44, 45, 2)
                && SLUPXC(slpost, 44, 45, 1) == SLUPXC(slpre, 44, 45, 1)
                && SLUPXC(slpost, 44, 45, 0) == SLUPXC(slpre, 44, 45, 0)),
              "SL2 strip-only region CHANGED vs pre-strip (non-vacuous)");
        // DEPTH READBACK ORACLE (the R99 lane reads the shared depth texture):
        // overlap texel = 0.25 EXACT (the static quad's depth survived), strip-
        // only texel = 0.5 EXACT (the strip wrote it), background = 1.0 EXACT.
        static float sldr[W * H];
        int slnr = nh3d_depth_readback_3d(sldr, (uint64_t)(W * H));
        CHECK(slnr == W * H, "SL2 depth readback count");
        printf("[hdcheck] SL2 depth overlap=%.9g strip=%.9g bg=%.9g\n",
               (double)sldr[45 * W + 18], (double)sldr[45 * W + 44], (double)sldr[2 * W + 2]);
        CHECK(sldr[45 * W + 18] == 0.25f, "SL2 depth overlap EXACT 0.25 (the static quad's depth - bit-exact)");
        CHECK(sldr[45 * W + 44] == 0.5f, "SL2 depth strip-only EXACT 0.5 (the strip wrote it - bit-exact)");
        CHECK(sldr[2 * W + 2] == 1.0f, "SL2 depth background EXACT 1.0 (cleared)");
    }

    // SL3. refusal battery (part-7 forms): NULL/non-finite light, non-finite
    // ambient, wrong lengths, clear_first=2 -> rc 1, counter unchanged.
    int slgen3 = nh3d_error_gen();
    {
        static float badlight[3] = { 0.0f, 0.0f, NAN };
        static float neglight[3] = { -INFINITY, 0.0f, 1.0f };
        CHECK(nh3d_compute_skin_render_3d(slvp, slalb, badlight, slamb, 1) == 1, "SL3 NaN light refused");
        CHECK(nh3d_compute_skin_render_3d(slvp, slalb, neglight, slamb, 1) == 1, "SL3 -inf light refused");
        CHECK(nh3d_compute_skin_render_3d(slvp, slalb, sllight, NAN, 1) == 1, "SL3 NaN ambient refused");
        CHECK(nh3d_compute_skin_render_3d(slvp, slalb, NULL, slamb, 1) == 1, "SL3 NULL light refused");
        CHECK(nh3d_compute_skin_render_3d(slvp, slalb, sllight, slamb, 2) == 1, "SL3 clear_first=2 refused");
        CHECK(nh3d_compute_skin_render(NULL, slvp, slalb, sllight, slamb, 1) == 1, "SL3 NULL host render refused");
    }
    CHECK(nh3d_error_gen() == slgen3, "SL3 refusals left the counter unchanged");

    // SL4. NEUTRALITY (the SK7 shape): mesh frame A, shaded skin ops BETWEEN
    // the renders, mesh frame B -> A == B BYTE-IDENTICAL (the part-7 lane
    // leaves the render lane untouched; the skin renders' own depth writes are
    // cleared by frame B's clear_first=1 - the standing frame-start convention).
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "SL4 frameA draw rc");
    CHECK(nh_composite() == 0, "SL4 frameA composite");
    static uint8_t slfrA[W * H * 4];
    CHECK(nh_copy_pixels(slfrA, (size_t)(W * H * 4)) == 0, "SL4 frameA copy");
    CHECK(!(SLUPXC(slfrA, 32, 32, 0) == 6 && SLUPXC(slfrA, 32, 32, 1) == 3 && SLUPXC(slfrA, 32, 32, 2) == 3),
          "SL4 frameA center is quad content (non-vacuity)");
    CHECK(nh3d_compute_skin_pose_3d(slpose[1], SLNJ) == 0, "SL4 skin pose rc");
    CHECK(nh3d_compute_skin_render_3d(slvp, slalb, sllight, slamb, 1) == 0, "SL4 skin render rc");
    CHECK(nh3d_draw_mesh_list_3d(uvw, 4, uui, 6, uvvo, uvn, uivo, uin, 1, qvp, udL, 0.25f, 1) == 0, "SL4 frameB draw rc");
    CHECK(nh_composite() == 0, "SL4 frameB composite");
    static uint8_t slfrB[W * H * 4];
    CHECK(nh_copy_pixels(slfrB, (size_t)(W * H * 4)) == 0, "SL4 frameB copy");
    int slnd = 0;
    for (size_t k = 0; k < sizeof(slfrA); k++) { if (slfrA[k] != slfrB[k]) slnd++; }
    printf("[hdcheck] SL4 neutrality framediff=%d\n", slnd);
    CHECK(slnd == 0, "SL4 render lane BYTE-IDENTICAL across shaded skin ops (neutrality)");

    // SL5. terminal hygiene: the counter still at the SL0 baseline.
    CHECK(nh3d_error_gen() == slgen0, "SL5 error counter STILL at the SL0 baseline (whole-section gate sanity)");

    // ========================================================================
    // SECTION SM (Arc C deepening part 8): SKINNING SHADOW-SLOT VARIANT.
    // Runs LAST (R101-R132 neutrality convention). The R132 arc priced the
    // shadow-slot binding shape as feasible-but-deferred; this section witnesses
    // the part-8 landing: fs_skin now multiplies the lit color by the BINARY
    // shadow factor sampled from the engine's SHARED slot-0 shadow map (the
    // fs_mesh composition verbatim), with the light-space position riding the
    // uniform's lvp field (uploaded from the standing slot-0 shadow state) and
    // the comparison bias riding the SHARED BiasU (uploaded per draw from the
    // standing slot-0 knob - the skinning lane READS the standing knob and
    // carries NO knob of its own). ALWAYS-ON (no knob): neutrality comes from
    // the all-lit degeneration (factor 1.0 -> c * 1.0 = c BYTE-EXACT) PLUS the
    // lane-usage opt-in (the pre-part-8 SK/SL legs above stay byte-identical -
    // their shadow map is all-lit when they run; the full-run measured diff
    // against the pre-change capture is zero).
    // Witness design (the P0 probe record - dyadic-exact, penumbra-free): the
    // AXIS-ALIGNED shadow light L=(0,0,1) (the viewproj builder handles it
    // without up-degeneracy: s=(1,0,0), u=(0,1,0)); a caster quad at z=2.5 over
    // a skinned receiver at z=0.5 casts a shadow whose light-space footprint
    // EQUALS the caster's world xy EXACTLY (parallel projection along Z) -> a
    // dyadic-exact screen-space boundary. Shading: albedo (1.0,0.6,0.2),
    // ambient 0.25, light (0,0,1), normal (0,0,1) -> lam=1 -> LIT (255,153,51),
    // SHADOWED (0,0,0) - every byte EXACT (axis-aligned normals + lights -> dot
    // in {-1,0,1}; UNORM round-to-nearest). Schedule: SM0 hygiene + the
    // axis-aligned shadow light. SM1 ALL-LIT DEGENERATION: the receiver renders
    // under an all-lit map -> the shadow-region probe reads FULL LIT (the
    // neutrality mechanism). SM2 SHADOW WITNESS: render the caster, re-render
    // the receiver -> the shadow-region probe reads BLACK, the lit probes stay
    // LIT, every changed pixel sits inside the caster footprint (boundary
    // containment). SM3 BIAS-KNOB POLICY: the standing slot-0 knob reaches the
    // lane (bias 0.08 > the 0.0625 receiver/caster depth difference flips the
    // shadow region back to LIT; the default 0.002 keeps it shadowed) + the
    // out-of-domain refusal (bias 1.0 > 0.1 refused closed). SM4 determinism
    // (twin renders byte-identical). SM5 terminal hygiene (counter at the SM0
    // baseline). SM6 state restore (hygiene: default light + all-lit map).
    // ========================================================================

    // SM0. hygiene: counter baseline + gi passthrough + the axis-aligned shadow
    // light (the set clears the map all-lit - the SM1 precondition).
    int smgen0 = nh3d_error_gen();
    nh_set_gi(1.0f);
    static float smlight[3] = { 0.0f, 0.0f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(smlight) == 0, "SM0 shadow light (0,0,1) set rc");
    // The receiver: ONE skinned quad (single bone, identity pose), stride-8 mesh
    // layout (pos3+nrm3+uv2). x[-2,2] y[-0.5,1.5] z=0.5 (main-view depth 0.5
    // EXACT), normal (0,0,1). PERIMETER order BL,BR,TR,TL (the part-7 lesson).
    enum { SMNV = 4, SMNI = 6, SMNJ = 1 };
    static float smverts[SMNV * 8], smattrs[SMNV * 8], sminvbind[SMNJ * 16], smpose[SMNJ * 16];
    static uint16_t smidx[SMNI];
    {
        static const float smxy[4][2] = { { -2.0f, -0.5f }, { 2.0f, -0.5f }, { 2.0f, 1.5f }, { -2.0f, 1.5f } };
        for (int k = 0; k < 4; k++) {
            smverts[k * 8 + 0] = smxy[k][0];
            smverts[k * 8 + 1] = smxy[k][1];
            smverts[k * 8 + 2] = 0.5f;
            smverts[k * 8 + 5] = 1.0f;               // normal (0,0,1)
            memset(smattrs + k * 8, 0, 8 * sizeof(float));
            smattrs[k * 8] = 1.0f;                   // w0 = 1
            smattrs[k * 8 + 4] = 0.0f;               // b0 = 0
        }
        const uint16_t smsix[6] = { 0, 1, 2, 0, 2, 3 };
        memcpy(smidx, smsix, sizeof(smsix));
        memset(sminvbind, 0, sizeof(sminvbind));
        sminvbind[0] = sminvbind[5] = sminvbind[10] = sminvbind[15] = 1.0f;
        memset(smpose, 0, sizeof(smpose));
        smpose[0] = smpose[5] = smpose[10] = smpose[15] = 1.0f;   // identity
    }
    // The caster (shadow-map-only geometry, mesh-lane stride-8 format): quad
    // x[-1,0] y[0,1] z=2.5, CCW-from-+Z winding (faces the light under the
    // shadow pipeline's Back-cull/CCW convention). Light-space footprint =
    // world xy EXACTLY (L=(0,0,1)) -> the shadow lands on the receiver's
    // x[-1,0] y[0,1] region with a dyadic-exact boundary.
    static float smcaster[4 * 8];
    static uint16_t smci[6];
    {
        static const float smcxy[4][2] = { { -1.0f, 0.0f }, { 0.0f, 0.0f }, { 0.0f, 1.0f }, { -1.0f, 1.0f } };
        for (int k = 0; k < 4; k++) {
            smcaster[k * 8 + 0] = smcxy[k][0];
            smcaster[k * 8 + 1] = smcxy[k][1];
            smcaster[k * 8 + 2] = 2.5f;
            smcaster[k * 8 + 5] = 1.0f;
        }
        const uint16_t smcsix[6] = { 0, 1, 2, 0, 2, 3 };
        memcpy(smci, smcsix, sizeof(smcsix));
    }
    const uint64_t smvo[1] = { 0 }, smvn[1] = { 4 }, smio[1] = { 0 }, smin[1] = { 6 };
    // The render VP (scale-only convention) + shading params.
    static float smvp[16], smalb[4], smlight2[3];
    memset(smvp, 0, sizeof(smvp));
    smvp[0] = 0.4f; smvp[5] = 0.4f; smvp[10] = 1.0f; smvp[13] = -0.6f; smvp[15] = 1.0f;
    smalb[0] = 1.0f; smalb[1] = 0.6f; smalb[2] = 0.2f; smalb[3] = 1.0f;
    smlight2[0] = 0.0f; smlight2[1] = 0.0f; smlight2[2] = 1.0f;
    static float smamb = 0.25f;
    // Probe pixels (world -> screen): the shadow footprint x[-1,0] y[0,1] maps
    // to px[19,32) py(38,51]; SHADOWED probe (26,45); LIT probes (44,44) and
    // (10,44). Expected: LIT (R,G,B)=(255,153,51) A=255; SHADOWED (0,0,0) A=255.

    // SM1. ALL-LIT DEGENERATION (the neutrality mechanism): the map is all-lit
    // (SM0's set cleared it; no shadow render yet). The factor must read 1.0
    // everywhere -> the shadow-region probe reads the FULL LIT bytes (identical
    // to the unshadowed pipeline's output - c * 1.0 = c BYTE-EXACT).
    CHECK(nh3d_compute_skin_setup_3d(smverts, SMNV, smattrs, sminvbind, SMNJ, smidx, SMNI) == 0, "SM1 setup rc");
    CHECK(nh3d_compute_skin_pose_3d(smpose, SMNJ) == 0, "SM1 pose rc");
    CHECK(nh3d_compute_skin_render_3d(smvp, smalb, smlight2, smamb, 1) == 0, "SM1 render (all-lit) rc");
    CHECK(nh_composite() == 0, "SM1 composite");
    static uint8_t smfrA[W * H * 4];
    CHECK(nh_copy_pixels(smfrA, (size_t)(W * H * 4)) == 0, "SM1 copy");
    printf("[hdcheck] SM1 all-lit shadowpos=(%u,%u,%u) litpos=(%u,%u,%u)\n",
           (unsigned)UPXC(smfrA, 26, 45, 2), (unsigned)UPXC(smfrA, 26, 45, 1), (unsigned)UPXC(smfrA, 26, 45, 0),
           (unsigned)UPXC(smfrA, 44, 44, 2), (unsigned)UPXC(smfrA, 44, 44, 1), (unsigned)UPXC(smfrA, 44, 44, 0));
    CHECK(UPXC(smfrA, 26, 45, 2) == 255 && UPXC(smfrA, 26, 45, 1) == 153 && UPXC(smfrA, 26, 45, 0) == 51 && UPXC(smfrA, 26, 45, 3) == 255,
          "SM1 all-lit: shadow-region probe reads FULL LIT (255,153,51) - factor 1.0 degeneration EXACT (neutrality mechanism)");
    CHECK(UPXC(smfrA, 44, 44, 2) == 255 && UPXC(smfrA, 44, 44, 1) == 153 && UPXC(smfrA, 44, 44, 0) == 51,
          "SM1 all-lit: lit-region probe reads (255,153,51)");

    // SM2. SHADOW WITNESS: render the caster into the shadow map, then re-draw
    // the receiver. THE TEETH: drop the sampling and the shadow region stays
    // lit; corrupt the bias and the boundary moves.
    CHECK(nh3d_shadow_render_3d(smcaster, 4, smci, 6, smvo, smvn, smio, smin, 1, 1) == 0, "SM2 shadow render rc");
    CHECK(nh3d_compute_skin_render_3d(smvp, smalb, smlight2, smamb, 1) == 0, "SM2 render (shadowed) rc");
    CHECK(nh_composite() == 0, "SM2 composite");
    static uint8_t smfrB[W * H * 4];
    CHECK(nh_copy_pixels(smfrB, (size_t)(W * H * 4)) == 0, "SM2 copy");
    printf("[hdcheck] SM2 shadowpos=(%u,%u,%u) litpos=(%u,%u,%u)\n",
           (unsigned)UPXC(smfrB, 26, 45, 2), (unsigned)UPXC(smfrB, 26, 45, 1), (unsigned)UPXC(smfrB, 26, 45, 0),
           (unsigned)UPXC(smfrB, 44, 44, 2), (unsigned)UPXC(smfrB, 44, 44, 1), (unsigned)UPXC(smfrB, 44, 44, 0));
    CHECK(UPXC(smfrB, 26, 45, 2) == 0 && UPXC(smfrB, 26, 45, 1) == 0 && UPXC(smfrB, 26, 45, 0) == 0,
          "SM2 shadowed probe reads BLACK (0,0,0) - the caster's shadow lands EXACTLY (dyadic design; THE TEETH: drop the sampling and this stays lit)");
    CHECK(UPXC(smfrB, 44, 44, 2) == 255 && UPXC(smfrB, 44, 44, 1) == 153 && UPXC(smfrB, 44, 44, 0) == 51,
          "SM2 lit probe stays (255,153,51) - boundary containment");
    CHECK(UPXC(smfrB, 10, 44, 2) == 255 && UPXC(smfrB, 10, 44, 1) == 153 && UPXC(smfrB, 10, 44, 0) == 51,
          "SM2 second lit probe stays (255,153,51)");
    // Non-vacuity: the frame CHANGED vs the all-lit frame (the shadow region).
    int smchg = 0;
    for (size_t k = 0; k < sizeof(smfrA); k++) { if (smfrA[k] != smfrB[k]) smchg++; }
    printf("[hdcheck] SM2 changed=%d\n", smchg);
    CHECK(smchg > 0, "SM2 frame differs from all-lit (non-vacuous)");
    // Boundary containment teeth: every changed pixel sits NEAR the caster's
    // screen footprint (theoretical px[19,32) py[38,51); the band adds a
    // 1-pixel margin for the shadow-map texel quantization - 1 texel = 0.03125
    // world = 0.4 px on screen).
    int smout = 0;
    for (int py = 0; py < H; py++) {
        for (int px = 0; px < W; px++) {
            const uint8_t *a = smfrA + ((size_t)py * W + px) * 4;
            const uint8_t *b = smfrB + ((size_t)py * W + px) * 4;
            if (a[0] != b[0] || a[1] != b[1] || a[2] != b[2] || a[3] != b[3]) {
                if (px < 18 || px >= 33 || py < 37 || py >= 52) smout++;
            }
        }
    }
    printf("[hdcheck] SM2 changed-outside-footprint=%d\n", smout);
    CHECK(smout == 0, "SM2 every changed pixel sits inside the caster footprint (boundary containment EXACT)");

    // SM3. BIAS-KNOB POLICY: the standing slot-0 bias knob reaches the lane.
    // The shadow region is SHADOWED at the default bias 0.002 (SM2). The flip
    // threshold here is receiver_depth - caster_depth = 0.0625 (ortho z: the
    // receiver at z=0.5 and caster at z=2.5 differ by 2.0 world units over the
    // [8,40] volume = 2/32). Raising the bias ABOVE that (in-domain 0.08) drops
    // the comparison reference below the caster's stored depth EVERYWHERE in
    // the footprint -> the shadow region flips back to LIT. This proves BOTH
    // that the uploaded bias IS the standing knob's value AND that the shader
    // subtracts it. (1.0 would flip harder but is OUTSIDE the [0,0.1] domain -
    // the setter correctly refuses it.)
    CHECK(nh3d_shadow_set_bias_3d(1.0f) == 1, "SM3 out-of-domain bias 1.0 REFUSED (fail-closed)");
    CHECK(nh3d_shadow_set_bias_3d(0.08f) == 0, "SM3 set bias 0.08 rc");
    CHECK(nh3d_compute_skin_render_3d(smvp, smalb, smlight2, smamb, 1) == 0, "SM3 render (bias 0.08) rc");
    CHECK(nh_composite() == 0, "SM3 composite");
    static uint8_t smfrC[W * H * 4];
    CHECK(nh_copy_pixels(smfrC, (size_t)(W * H * 4)) == 0, "SM3 copy");
    printf("[hdcheck] SM3 shadowpos=(%u,%u,%u)\n",
           (unsigned)UPXC(smfrC, 26, 45, 2), (unsigned)UPXC(smfrC, 26, 45, 1), (unsigned)UPXC(smfrC, 26, 45, 0));
    CHECK(UPXC(smfrC, 26, 45, 2) == 255 && UPXC(smfrC, 26, 45, 1) == 153 && UPXC(smfrC, 26, 45, 0) == 51,
          "SM3 bias=0.08 (> 0.0625 threshold) flips the shadow region to LIT - the standing bias knob REACHES the skinning lane (policy evidence)");
    CHECK(UPXC(smfrC, 44, 44, 2) == 255 && UPXC(smfrC, 44, 44, 1) == 153 && UPXC(smfrC, 44, 44, 0) == 51,
          "SM3 lit probes stay LIT at bias 0.08 (stored 1.0 background unaffected)");
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "SM3 restore bias rc");

    // SM4. DETERMINISM: twin renders of the same state byte-identical.
    CHECK(nh3d_compute_skin_render_3d(smvp, smalb, smlight2, smamb, 1) == 0, "SM4 twin render 1 rc");
    CHECK(nh_composite() == 0, "SM4 composite 1");
    static uint8_t smfrD1[W * H * 4], smfrD2[W * H * 4];
    CHECK(nh_copy_pixels(smfrD1, (size_t)(W * H * 4)) == 0, "SM4 copy 1");
    CHECK(nh3d_compute_skin_render_3d(smvp, smalb, smlight2, smamb, 1) == 0, "SM4 twin render 2 rc");
    CHECK(nh_composite() == 0, "SM4 composite 2");
    CHECK(nh_copy_pixels(smfrD2, (size_t)(W * H * 4)) == 0, "SM4 copy 2");
    int smdd = 0;
    for (size_t k = 0; k < sizeof(smfrD1); k++) { if (smfrD1[k] != smfrD2[k]) smdd++; }
    printf("[hdcheck] SM4 determinism framediff=%d\n", smdd);
    CHECK(smdd == 0, "SM4 twin renders byte-identical (determinism)");

    // SM5. terminal hygiene: the counter still at the SM0 baseline (the WHOLE
    // part-8 section - creation + every dispatch + every copy + every refusal -
    // fired ZERO Path-A errors on the clean path).
    CHECK(nh3d_error_gen() == smgen0, "SM5 error counter STILL at the SM0 baseline (whole-section gate sanity)");

    // SM6. state restore (hygiene): the default light (the set clears the map
    // all-lit - the documented pre-shadow-render state) + the bias already
    // restored in SM3. Nothing runs after SM, so this is purely for the
    // module's clean-state invariant.
    static float smdeflight[3] = { 0.25f, 0.25f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(smdeflight) == 0, "SM6 restore default light rc");

    // SECTION MA (Round-134): GPU-lane material honoring on the DEFAULT
    // fragment stage - the import arc's crossover. fs_mesh now consumes the
    // MatU material uniform at binding 6 (albedo factor x atlas texel +
    // additive emission + unlit bypassing lighting AND shadow), and the
    // R107/R112 module-state setter family is REAL for the default lane.
    // SCENE: the standing 256x256 tile atlas (make_atlas: tile 0 RED
    // (255,0,0), tile 1 BLUE (0,0,255), the rest GRAY (128,128,128)) - NO
    // second upload (the mesh lane's bind group captured the atlas view at
    // creation; the standing atlas IS the witness surface). A full-screen
    // clip-space quad (vertices +-1, z = 0.5, identity m, normals (0,0,1)
    // EXACT, UVs [0,1]^2 spanning the whole atlas, indices CCW-from-+Z) maps
    // framebuffer pixels to atlas texels 1:1/4; the three probes sit 14+
    // texels inside their tiles (bilinear taps never mix tiles):
    //   (4,4)  -> texel (18,18)  -> tile 0 RED
    //   (12,4) -> texel (50,18)  -> tile 1 BLUE
    //   (20,4) -> texel (82,18)  -> tile 2 GRAY
    // EXACT-ORACLE DESIGN: light (0,0,1) on the +Z-normal quad -> lam = 1.0
    // EXACT; ambient 0.5 -> k = 0.5 + (1-0.5)*1.0 = 1.0 EXACT; the shadow map
    // reset all-lit (MA0) -> sh = 1.0. Expected bytes are round-to-nearest of
    // the ideal products; every asserted value sits >= 0.2 from a .5
    // quantization boundary (margins documented per check; ulp exposure
    // ~1e-4), so the oracles are deterministic EXACT bytes, not bands. The
    // PBR variant's matching unlit path (fs_mesh_pbr base+emission early
    // return) is pre-verified by the standalone probe's Q5 mode on real Metal
    // (module parse + exact (102,153,204) oracle + flag-consumed); the
    // standing Q suite pins the kernel parity - this section stays
    // Lambert-lane (the arc's deliverable).
    // Q9/T4 PIN-FLIP NOTE (honest accounting, the R126 precedent): those two
    // standing witnesses compared knob-off redraws against the Q0 baseline
    // while the Q/T sections' dirty material state was in place - invisible
    // pre-round-134 (only the PBR variant consumed it), visible now (the
    // default lane consumes it too - the arc's feature). They now restore the
    // DEFAULT material state before the comparison; their INTENT (knob-off
    // path == baseline) is preserved under the refined contract, and every
    // other standing section's output stays byte-identical (measured diff).
    int magen0 = nh3d_error_gen();
    nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
    static float madeflight[3] = { 0.25f, 0.25f, 1.0f };
    CHECK(nh3d_shadow_set_light_3d(madeflight) == 0, "MA0 shadow all-lit reset rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "MA0 material defaults rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "MA0 emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "MA0 unlit off rc");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "MA0 PBR off rc");
    // The quad scene + the exact-design lights.
    static const float maquad[4 * 8] = {
        -1.0f,  1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  0.0f, 0.0f,
         1.0f,  1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  1.0f, 0.0f,
         1.0f, -1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  1.0f, 1.0f,
        -1.0f, -1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  0.0f, 1.0f,
    };
    static const uint16_t maiidx[6] = { 0, 3, 2, 0, 2, 1 };
    static const uint64_t mavo[1] = { 0u };
    static const uint64_t mavn[1] = { 4u };
    static const uint64_t maioff[1] = { 0u };
    static const uint64_t macnt[1] = { 6u };
    static float mavid[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 };
    static float malA[3] = { 0.0f, 0.0f, 1.0f };   // lam = 1.0 EXACT on +Z normals
    static float malB[3] = { 0.6f, 0.8f, 0.0f };   // unit; lam = 0 EXACT (z = 0)
    #define MA_DRAW(light3, amb) \
        nh3d_draw_mesh_list_3d(maquad, 4, maiidx, 6, mavo, mavn, maioff, macnt, 1, \
                               mavid, light3, amb, 1)
    // MA1. DEGENERATE (the neutrality mechanism at the harness level): the
    // DEFAULT material state renders the raw texels EXACTLY (white albedo x
    // texel x k=1 x sh=1 + 0 - the UNORM round-trip is the identity).
    // The frame lives at SECTION scope (MA3's zero-inertness comparison reads
    // it after this block closes).
    static uint8_t mafrD[W * H * 4];
    {
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA1 draw rc");
        CHECK(nh_composite() == 0, "MA1 composite");
        CHECK(nh_copy_pixels(mafrD, (size_t)(W * H * 4)) == 0, "MA1 copy");
        CHECK(UPXC(mafrD, 4, 4, 2) == 255 && UPXC(mafrD, 4, 4, 1) == 0 && UPXC(mafrD, 4, 4, 0) == 0 &&
              UPXC(mafrD, 12, 4, 2) == 0 && UPXC(mafrD, 12, 4, 1) == 0 && UPXC(mafrD, 12, 4, 0) == 255 &&
              UPXC(mafrD, 20, 4, 2) == 128 && UPXC(mafrD, 20, 4, 1) == 128 && UPXC(mafrD, 20, 4, 0) == 128,
              "MA1 default-state degeneration: raw texels EXACT (red/blue/gray tiles; white/zero/off inert)");
    }
    // MA2. ALBEDO x TEXTURE: factor (0.4, 0.8, 0.2). Ideal products:
    // red (102,0,0) EXACT-integer; blue (0,0,51) EXACT-integer; gray
    // (51.2, 102.4, 25.6) -> (51,102,26) with margins 0.2/0.4/0.4 from the
    // .5 boundaries (round-to-nearest; ulp exposure ~1e-4 cannot cross).
    CHECK(nh3d_set_material_3d(0.4f, 0.8f, 0.2f, 0.0f, 1.0f) == 0, "MA2 albedo set rc");
    {
        static uint8_t mafrA[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA2 draw rc");
        CHECK(nh_composite() == 0, "MA2 composite");
        CHECK(nh_copy_pixels(mafrA, (size_t)(W * H * 4)) == 0, "MA2 copy");
        CHECK(UPXC(mafrA, 4, 4, 2) == 102 && UPXC(mafrA, 4, 4, 1) == 0 && UPXC(mafrA, 4, 4, 0) == 0 &&
              UPXC(mafrA, 12, 4, 2) == 0 && UPXC(mafrA, 12, 4, 1) == 0 && UPXC(mafrA, 12, 4, 0) == 51 &&
              UPXC(mafrA, 20, 4, 2) == 51 && UPXC(mafrA, 20, 4, 1) == 102 && UPXC(mafrA, 20, 4, 0) == 26,
              "MA2 albedo factor x texture (102,0,0)/(0,0,51)/(51,102,26) - margins 0.2/0.4/0.4");
    }
    // MA3. EMISSION ADDITION: white albedo + (51/255, 63/255, 51/255) ->
    // integer byte additions over the lit (= texel at k=1) result. The GRAY
    // probe is fully unclamped (179,191,179 - the per-channel addition proof);
    // red/blue clamp on their 255 channel (the documented UNORM clamp class -
    // the unclamped channels still pin the addition). Then the ZERO override
    // must equal the MA1 frame BYTE-IDENTICALLY (additive inertness, the R112
    // level-(b) pattern).
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "MA3 albedo white rc");
    CHECK(nh3d_set_material_emission_3d(51.0f / 255.0f, 63.0f / 255.0f, 51.0f / 255.0f) == 0, "MA3 emission set rc");
    {
        static uint8_t mafrE[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA3 draw rc");
        CHECK(nh_composite() == 0, "MA3 composite");
        CHECK(nh_copy_pixels(mafrE, (size_t)(W * H * 4)) == 0, "MA3 copy");
        CHECK(UPXC(mafrE, 20, 4, 2) == 179 && UPXC(mafrE, 20, 4, 1) == 191 && UPXC(mafrE, 20, 4, 0) == 179 &&
              UPXC(mafrE, 4, 4, 2) == 255 && UPXC(mafrE, 4, 4, 1) == 63 && UPXC(mafrE, 4, 4, 0) == 51 &&
              UPXC(mafrE, 12, 4, 2) == 51 && UPXC(mafrE, 12, 4, 1) == 63 && UPXC(mafrE, 12, 4, 0) == 255,
              "MA3 emission ADDS per channel (gray 179,191,179 unclamped EXACT; red/blue clamp documented)");
    }
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "MA3 emission zero rc");
    {
        static uint8_t mafrE0[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA3 zero-override draw rc");
        CHECK(nh_composite() == 0, "MA3 zero-override composite");
        CHECK(nh_copy_pixels(mafrE0, (size_t)(W * H * 4)) == 0, "MA3 zero-override copy");
        int mae0 = 0;
        for (size_t k = 0; k < sizeof(mafrE0); k++) { if (mafrD[k] != mafrE0[k]) mae0++; }
        printf("[hdcheck] MA3 zero-emission framediff=%d\n", mae0);
        CHECK(mae0 == 0, "MA3 zero-emission override BYTE-IDENTICAL to the degenerate frame (additive inertness)");
    }
    // MA4. UNLIT BYPASS: albedo (0.4, 0.4, 0.4) monochrome + unlit ON -> the
    // flat factor x texel oracle under BOTH lights (LIGHT-DIRECTION
    // INVARIANCE: lighting AND shadow bypassed - framediff 0), then the
    // flag-OFF control under L2 (k = 0.5 EXACT: lam = 0 -> halved products:
    // red (51,0,0), blue (0,0,51), gray (25.6 -> 26, margin 0.4)) which must
    // DIFFER from the unlit frame (the flag is CONSUMED, not inert).
    CHECK(nh3d_set_material_3d(0.4f, 0.4f, 0.4f, 0.0f, 1.0f) == 0, "MA4 albedo set rc");
    CHECK(nh3d_set_material_unlit_3d(1) == 0, "MA4 unlit on rc");
    // The unlit frames live at SECTION scope (MA5's no-mutation comparison
    // reads mafrU1 after this block closes).
    static uint8_t mafrU1[W * H * 4], mafrU2[W * H * 4];
    {
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA4 unlit draw 1 rc");
        CHECK(nh_composite() == 0, "MA4 unlit composite 1");
        CHECK(nh_copy_pixels(mafrU1, (size_t)(W * H * 4)) == 0, "MA4 unlit copy 1");
        CHECK(nh3d_draw_mesh_list_3d(maquad, 4, maiidx, 6, mavo, mavn, maioff, macnt, 1,
                                     mavid, malB, 0.5f, 1) == 0, "MA4 unlit draw 2 rc");
        CHECK(nh_composite() == 0, "MA4 unlit composite 2");
        CHECK(nh_copy_pixels(mafrU2, (size_t)(W * H * 4)) == 0, "MA4 unlit copy 2");
        int mau = 0;
        for (size_t k = 0; k < sizeof(mafrU1); k++) { if (mafrU1[k] != mafrU2[k]) mau++; }
        printf("[hdcheck] MA4 unlit light-invariance framediff=%d\n", mau);
        CHECK(mau == 0, "MA4 unlit LIGHT-DIRECTION INVARIANCE (byte-identical across lights)");
        CHECK(UPXC(mafrU1, 4, 4, 2) == 102 && UPXC(mafrU1, 4, 4, 1) == 0 && UPXC(mafrU1, 4, 4, 0) == 0 &&
              UPXC(mafrU1, 12, 4, 2) == 0 && UPXC(mafrU1, 12, 4, 1) == 0 && UPXC(mafrU1, 12, 4, 0) == 102 &&
              UPXC(mafrU1, 20, 4, 2) == 51 && UPXC(mafrU1, 20, 4, 1) == 51 && UPXC(mafrU1, 20, 4, 0) == 51,
              "MA4 unlit flat albedo x texture EXACT (102,0,0)/(0,0,102)/(51,51,51; gray margin 0.2)");
    }
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "MA4 unlit off rc");
    {
        static uint8_t mafrC[W * H * 4];
        CHECK(nh3d_draw_mesh_list_3d(maquad, 4, maiidx, 6, mavo, mavn, maioff, macnt, 1,
                                     mavid, malB, 0.5f, 1) == 0, "MA4 control draw rc");
        CHECK(nh_composite() == 0, "MA4 control composite");
        CHECK(nh_copy_pixels(mafrC, (size_t)(W * H * 4)) == 0, "MA4 control copy");
        CHECK(UPXC(mafrC, 4, 4, 2) == 51 && UPXC(mafrC, 4, 4, 1) == 0 && UPXC(mafrC, 4, 4, 0) == 0 &&
              UPXC(mafrC, 12, 4, 2) == 0 && UPXC(mafrC, 12, 4, 1) == 0 && UPXC(mafrC, 12, 4, 0) == 51 &&
              UPXC(mafrC, 20, 4, 2) == 26 && UPXC(mafrC, 20, 4, 1) == 26 && UPXC(mafrC, 20, 4, 0) == 26,
              "MA4 flag-off control k=0.5 EXACT (51,0,0)/(0,0,51)/(26,26,26; margin 0.4)");
        int mcd = 0;
        for (size_t k = 0; k < sizeof(mafrC); k++) { if (mafrU1[k] != mafrC[k]) mcd++; }
        CHECK(mcd > 0, "MA4 FLAG CONSUMED: unlit-on differs from unlit-off under the same light");
    }
    // MA5. REFUSAL BATTERY + behavioral no-mutation: enabled outside {0,1} /
    // NULL host refuse closed; a refusal mutates nothing (the next draw with
    // the standing unlit-ON state is byte-identical to the MA4 unlit frame).
    CHECK(nh3d_set_material_unlit_3d(2) == 1, "MA5 enabled=2 REFUSED");
    CHECK(nh3d_set_material_unlit_3d(-1) == 1, "MA5 enabled=-1 REFUSED");
    CHECK(nh3d_set_material_unlit(NULL, 1) == 1, "MA5 NULL host core REFUSED");
    CHECK(nh3d_set_material_unlit_3d(1) == 0, "MA5 re-arm unlit rc");
    {
        static uint8_t mafrR[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA5 post-refusal draw rc");
        CHECK(nh_composite() == 0, "MA5 post-refusal composite");
        CHECK(nh_copy_pixels(mafrR, (size_t)(W * H * 4)) == 0, "MA5 post-refusal copy");
        int mar = 0;
        for (size_t k = 0; k < sizeof(mafrR); k++) { if (mafrR[k] != mafrU1[k]) mar++; }
        printf("[hdcheck] MA5 refusal no-mutation framediff=%d\n", mar);
        CHECK(mar == 0, "MA5 refusals left the render byte-identical (no mutation)");
    }
    // MA6. DETERMINISM: twin renders of the same state byte-identical.
    {
        static uint8_t mafrT1[W * H * 4], mafrT2[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA6 twin 1 rc");
        CHECK(nh_composite() == 0, "MA6 twin 1 composite");
        CHECK(nh_copy_pixels(mafrT1, (size_t)(W * H * 4)) == 0, "MA6 twin 1 copy");
        CHECK(MA_DRAW(malA, 0.5f) == 0, "MA6 twin 2 rc");
        CHECK(nh_composite() == 0, "MA6 twin 2 composite");
        CHECK(nh_copy_pixels(mafrT2, (size_t)(W * H * 4)) == 0, "MA6 twin 2 copy");
        int mat = 0;
        for (size_t k = 0; k < sizeof(mafrT1); k++) { if (mafrT1[k] != mafrT2[k]) mat++; }
        printf("[hdcheck] MA6 determinism framediff=%d\n", mat);
        CHECK(mat == 0, "MA6 twin renders byte-identical (determinism)");
    }
    // MA7. terminal hygiene: the counter still at the MA0 baseline (the whole
    // section fired ZERO Path-A errors) + the default material state restored.
    CHECK(nh3d_error_gen() == magen0, "MA7 error counter STILL at the MA0 baseline");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "MA7 restore material rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "MA7 restore emission rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "MA7 restore unlit rc");

    // SECTION MB (Round-135): GPU-lane alpha blending - the transparent
    // pipeline variant (blend state SrcAlpha/OneMinusSrcAlpha/Add + depth
    // WRITE disabled, test retained) + the MatU alpha field (@12, the former
    // pad0). SCENE: the standing MA quad + clip-z variants of it (the engine's
    // depth comparison is strict Less - overlays sit CLOSER than the canvas
    // they composite onto; the z values below are chosen so every overlay
    // passes its test against the canvas's stored depth). EXACT-ORACLE DESIGN:
    // every asserted byte is an INTEGER result of dyadic src-over composites
    // (coverage 0.5; source channels chosen parity-safe against the dst - no
    // .5 quantization boundary anywhere; ulp exposure ~1e-4). The flat
    // emission sources are texel-independent (unlit black albedo x texel +
    // emission), so the atlas tiles never enter the color oracles; the tile
    // ALPHAs (all 255) make ea = alpha x 1.0 exact.
    int mbgen0 = nh3d_error_gen();
    nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
    CHECK(nh3d_shadow_set_light_3d(madeflight) == 0, "MB0 shadow all-lit reset rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "MB0 material defaults rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "MB0 emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "MB0 unlit off rc");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "MB0 PBR off rc");
    CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB0 alpha default rc");
    // Clip-z quad variants of the MA quad (same shape, different z).
    static const float mbq3[4 * 8] = {
        -1.0f,  1.0f, 0.3f,  0.0f, 0.0f, 1.0f,  0.0f, 0.0f,
         1.0f,  1.0f, 0.3f,  0.0f, 0.0f, 1.0f,  1.0f, 0.0f,
         1.0f, -1.0f, 0.3f,  0.0f, 0.0f, 1.0f,  1.0f, 1.0f,
        -1.0f, -1.0f, 0.3f,  0.0f, 0.0f, 1.0f,  0.0f, 1.0f,
    };
    static const float mbq4[4 * 8] = {
        -1.0f,  1.0f, 0.4f,  0.0f, 0.0f, 1.0f,  0.0f, 0.0f,
         1.0f,  1.0f, 0.4f,  0.0f, 0.0f, 1.0f,  1.0f, 0.0f,
         1.0f, -1.0f, 0.4f,  0.0f, 0.0f, 1.0f,  1.0f, 1.0f,
        -1.0f, -1.0f, 0.4f,  0.0f, 0.0f, 1.0f,  0.0f, 1.0f,
    };
    static const float mbq6[4 * 8] = {
        -1.0f,  1.0f, 0.6f,  0.0f, 0.0f, 1.0f,  0.0f, 0.0f,
         1.0f,  1.0f, 0.6f,  0.0f, 0.0f, 1.0f,  1.0f, 0.0f,
         1.0f, -1.0f, 0.6f,  0.0f, 0.0f, 1.0f,  1.0f, 1.0f,
        -1.0f, -1.0f, 0.6f,  0.0f, 0.0f, 1.0f,  0.0f, 1.0f,
    };
    #define MB_DRAW(quad, light3, amb, clear_first) \
        nh3d_draw_mesh_list_3d(quad, 4, maiidx, 6, mavo, mavn, maioff, macnt, 1, \
                               mavid, light3, amb, clear_first)
    // MB1. OPAQUE-PATH NEUTRALITY: alpha EXPLICITLY 1.0 keeps the draw on the
    // binary pipeline - the raw-texel degeneration oracle holds (the MA1
    // bytes at the three tile probes).
    static uint8_t mbfrO[W * H * 4];
    {
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB1 draw rc");
        CHECK(nh_composite() == 0, "MB1 composite");
        CHECK(nh_copy_pixels(mbfrO, (size_t)(W * H * 4)) == 0, "MB1 copy");
        CHECK(UPXC(mbfrO, 4, 4, 2) == 255 && UPXC(mbfrO, 4, 4, 1) == 0 && UPXC(mbfrO, 4, 4, 0) == 0 &&
              UPXC(mbfrO, 12, 4, 2) == 0 && UPXC(mbfrO, 12, 4, 1) == 0 && UPXC(mbfrO, 12, 4, 0) == 255 &&
              UPXC(mbfrO, 20, 4, 2) == 128 && UPXC(mbfrO, 20, 4, 1) == 128 && UPXC(mbfrO, 20, 4, 0) == 128,
              "MB1 alpha=1.0 opaque path: raw texels EXACT (selection rule keeps the binary pipeline)");
    }
    // MB2. TRANSLUCENT SRC-OVER ORACLE: canvas (maquad, opaque binary path,
    // unlit black albedo + emission (100,100,100)/255 -> flat (100,100,100) +
    // depth 0.75) then the fg overlay (mbq4, clip z 0.4 -> depth 0.7 < 0.75
    // passes the canvas's stored depth; unlit black albedo + emission
    // (200,50,150)/255; alpha 0.5 -> ea = 0.5 x texel_alpha(1.0) = 0.5):
    // out = 0.5*(200,50,150) + 0.5*(100,100,100) = (150,75,125) EXACT at
    // every probe (the hardware src-over matches the hand-computed integer).
    static uint8_t mbfrT[W * H * 4];
    {
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "MB2 canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "MB2 canvas emission rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "MB2 canvas unlit rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB2 canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB2 canvas draw rc");
        CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "MB2 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "MB2 fg alpha rc");
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "MB2 fg draw rc");
        CHECK(nh_composite() == 0, "MB2 composite");
        CHECK(nh_copy_pixels(mbfrT, (size_t)(W * H * 4)) == 0, "MB2 copy");
        CHECK(UPXC(mbfrT, 4, 4, 2) == 150 && UPXC(mbfrT, 4, 4, 1) == 75 && UPXC(mbfrT, 4, 4, 0) == 125 &&
              UPXC(mbfrT, 32, 32, 2) == 150 && UPXC(mbfrT, 32, 32, 1) == 75 && UPXC(mbfrT, 32, 32, 0) == 125 &&
              UPXC(mbfrT, 60, 60, 2) == 150 && UPXC(mbfrT, 60, 60, 1) == 75 && UPXC(mbfrT, 60, 60, 0) == 125,
              "MB2 translucent src-over oracle (150,75,125) EXACT over the (100,100,100) canvas");
    }
    // MB3. DEPTH CONVENTION (the sw3d transparent-does-not-write-depth
    // parity): (a) NO-WRITE - a lone translucent draw leaves the cleared
    // depth EXACTLY 1.0 (the f32 readback proves it); (b) TEST-RETAINED - a
    // FAR translucent overlay (mbq6, depth 0.8) behind the near opaque canvas
    // (maquad, stored 0.75) is OCCLUDED (strict Less fails): the frame stays
    // the canvas bytes; (c) STACKING - two translucent layers both CLOSER
    // than the canvas (mbq3 depth 0.65, then mbq4 depth 0.7, both against the
    // canvas's 0.75 - neither writes) BOTH blend: the final pixel is the
    // double composite (125,114,163) EXACT; had the lane written depth, the
    // second layer would be occluded and the frame would stop at (150,75,125).
    static float mbdr[W * H];
    static uint8_t mbfrD[W * H * 4];
    {
        // (a) no-write: fresh clear + one translucent draw; depth stays 1.0.
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "MB3a albedo rc");
        CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "MB3a emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "MB3a alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB3a draw rc");
        int ndr = nh3d_depth_readback_3d(mbdr, (uint64_t)(W * H));
        CHECK(ndr == W * H, "MB3a depth readback count");
        int mb3aok = 1;
        for (int i = 0; i < W * H; i++) { if (mbdr[i] != 1.0f) { mb3aok = 0; break; } }
        CHECK(mb3aok, "MB3a translucent draw leaves depth EXACTLY 1.0 (no write)");
        // (b) test-retained: near opaque canvas + far translucent overlay.
        CHECK(nh3d_set_material_emission_3d(30.0f / 255.0f, 60.0f / 255.0f, 90.0f / 255.0f) == 0, "MB3b canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB3b canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB3b canvas draw rc");
        CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "MB3b overlay emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "MB3b overlay alpha rc");
        CHECK(MB_DRAW(mbq6, malA, 0.5f, 0) == 0, "MB3b overlay draw rc");
        CHECK(nh_composite() == 0, "MB3b composite");
        CHECK(nh_copy_pixels(mbfrD, (size_t)(W * H * 4)) == 0, "MB3b copy");
        CHECK(UPXC(mbfrD, 4, 4, 2) == 30 && UPXC(mbfrD, 4, 4, 1) == 60 && UPXC(mbfrD, 4, 4, 0) == 90 &&
              UPXC(mbfrD, 32, 32, 2) == 30 && UPXC(mbfrD, 32, 32, 1) == 60 && UPXC(mbfrD, 32, 32, 0) == 90,
              "MB3b far translucent OCCLUDED by the near opaque depth writer (test RETAINED)");
        // (c) stacking: canvas + two translucent layers (both pass, neither
        // writes). Layer 1: (200,50,150) a=0.5 -> (150,75,125); layer 2:
        // (100,153,201) a=0.5 -> 0.5*(100,153,201) + 0.5*(150,75,125) =
        // (125,114,163) EXACT integers.
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "MB3c canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB3c canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB3c canvas draw rc");
        CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "MB3c layer1 emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "MB3c layer1 alpha rc");
        CHECK(MB_DRAW(mbq3, malA, 0.5f, 0) == 0, "MB3c layer1 draw rc");
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 153.0f / 255.0f, 201.0f / 255.0f) == 0, "MB3c layer2 emission rc");
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "MB3c layer2 draw rc");
        CHECK(nh_composite() == 0, "MB3c composite");
        CHECK(nh_copy_pixels(mbfrD, (size_t)(W * H * 4)) == 0, "MB3c copy");
        CHECK(UPXC(mbfrD, 4, 4, 2) == 125 && UPXC(mbfrD, 4, 4, 1) == 114 && UPXC(mbfrD, 4, 4, 0) == 163 &&
              UPXC(mbfrD, 32, 32, 2) == 125 && UPXC(mbfrD, 32, 32, 1) == 114 && UPXC(mbfrD, 32, 32, 0) == 163,
              "MB3c stacked translucent layers BOTH blend -> (125,114,163) EXACT (no depth write between them)");
    }
    // MB4. METALLIC/ROUGHNESS STRUCTURAL PIN (the R133 sw3d precedent, GPU
    // side): the BINARY stage PROVABLY IGNORES m/r - an m=0/r=1 render and an
    // m=1/r=0 render under the DEFAULT pipeline are BYTE-IDENTICAL (framediff
    // 0). The standing Q-section grid pins the PBR variant's kernel arithmetic
    // against the CPU oracle; this section pins the ignore half of the policy
    // at the harness level (the demo leg carries the consume half end-to-end).
    {
        static uint8_t mbfrM0[W * H * 4], mbfrM1[W * H * 4];
        CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 0.0f, 1.0f) == 0, "MB4 dielectric set rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB4 dielectric draw rc");
        CHECK(nh_composite() == 0, "MB4 dielectric composite");
        CHECK(nh_copy_pixels(mbfrM0, (size_t)(W * H * 4)) == 0, "MB4 dielectric copy");
        CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 1.0f, 0.0f) == 0, "MB4 metal set rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB4 metal draw rc");
        CHECK(nh_composite() == 0, "MB4 metal composite");
        CHECK(nh_copy_pixels(mbfrM1, (size_t)(W * H * 4)) == 0, "MB4 metal copy");
        int mb4d = 0;
        for (size_t k = 0; k < sizeof(mbfrM0); k++) { if (mbfrM0[k] != mbfrM1[k]) mb4d++; }
        printf("[hdcheck] MB4 mr-ignore framediff=%d\n", mb4d);
        CHECK(mb4d == 0, "MB4 binary stage ignores metallic/roughness (structural pin, exact)");
    }
    // MB5. ALPHA SETTER REFUSALS + DOMAIN + NO-MUTATION: NULL host, NaN,
    // +inf, -inf refuse closed (rc 1) with NO state mutation; finite
    // OUT-OF-DOMAIN values ACCEPT (rc 0) and clamp fail-safe in the shader
    // (alpha=-0.5 -> coverage 0 -> the fragment is invisible; alpha=1.5 ->
    // the selection rule keeps the OPAQUE path -> raw overwrite). The
    // no-mutation proof is SINGLE-ALPHA and SHARP: the reference frame is
    // built with alpha 0.5, the refusals fire, then the SAME state redraws
    // with NO setter call in between - any mutation (a zeros-write, a NaN
    // store) changes the composite bytes. Parity design: the fg emission
    // (199,99,150)/255 over the engine clear (3,3,6) at coverage 0.5 gives
    // (101,51,78) EXACT (every channel sum even - no .5 boundary).
    {
        static uint8_t mbfrR[W * H * 4], mbfrR2[W * H * 4];
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "MB5 ref albedo rc");
        CHECK(nh3d_set_material_emission_3d(199.0f / 255.0f, 99.0f / 255.0f, 150.0f / 255.0f) == 0, "MB5 ref emission rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "MB5 ref unlit rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "MB5 ref alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB5 ref draw rc");
        CHECK(nh_composite() == 0, "MB5 ref composite");
        CHECK(nh_copy_pixels(mbfrR, (size_t)(W * H * 4)) == 0, "MB5 ref copy");
        CHECK(UPXC(mbfrR, 32, 32, 2) == 101 && UPXC(mbfrR, 32, 32, 1) == 51 && UPXC(mbfrR, 32, 32, 0) == 78,
              "MB5 reference frame: 0.5*(199,99,150) + 0.5*clear(3,3,6) = (101,51,78) EXACT");
        // The refusal battery fires BETWEEN the two frames below.
        CHECK(nh3d_set_material_alpha(NULL, 0.5f) == 1, "MB5 NULL host refused");
        CHECK(nh3d_set_material_alpha_3d(0.0f / 0.0f) == 1, "MB5 NaN refused");
        CHECK(nh3d_set_material_alpha_3d(1.0f / 0.0f) == 1, "MB5 +inf refused");
        CHECK(nh3d_set_material_alpha_3d(-1.0f / 0.0f) == 1, "MB5 -inf refused");
        // NO setter call between the refusals and this redraw: the state must
        // still be the reference state (alpha 0.5 among it).
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB5 post-refusal redraw rc");
        CHECK(nh_composite() == 0, "MB5 post-refusal composite");
        CHECK(nh_copy_pixels(mbfrR2, (size_t)(W * H * 4)) == 0, "MB5 post-refusal copy");
        int mb5d = 0;
        for (size_t k = 0; k < sizeof(mbfrR); k++) { if (mbfrR[k] != mbfrR2[k]) mb5d++; }
        printf("[hdcheck] MB5 no-mutation framediff=%d\n", mb5d);
        CHECK(mb5d == 0, "MB5 refusals left the module state untouched (no-mutation proof)");
        // Domain: the (100,100,100) canvas rebuilt once, then each domain
        // probe composites over it. alpha=-0.5 accepted, clamps to coverage 0
        // -> the fg fragment is INVISIBLE (the frame stays the canvas
        // (100,100,100) EXACTLY - the sw3d lane's fail-safe clamp parity).
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "MB5 canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB5 canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB5 canvas draw rc");
        CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "MB5 neg-alpha fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(-0.5f) == 0, "MB5 negative alpha accepted rc");
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "MB5 neg-alpha fg draw rc");
        CHECK(nh_composite() == 0, "MB5 neg-alpha composite");
        CHECK(nh_copy_pixels(mbfrR, (size_t)(W * H * 4)) == 0, "MB5 neg-alpha copy");
        CHECK(UPXC(mbfrR, 32, 32, 2) == 100 && UPXC(mbfrR, 32, 32, 1) == 100 && UPXC(mbfrR, 32, 32, 0) == 100,
              "MB5 alpha=-0.5 clamps fail-safe to coverage 0 (frame stays the canvas EXACTLY)");
        // alpha=1.5 accepted -> the selection rule keeps the OPAQUE path ->
        // raw overwrite (200,50,150) EXACTLY (the sw3d a>=1 parity).
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB5 >1-alpha canvas redraw rc");
        CHECK(nh3d_set_material_alpha_3d(1.5f) == 0, "MB5 >1 alpha accepted rc");
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "MB5 >1-alpha fg draw rc");
        CHECK(nh_composite() == 0, "MB5 >1-alpha composite");
        CHECK(nh_copy_pixels(mbfrR, (size_t)(W * H * 4)) == 0, "MB5 >1-alpha copy");
        CHECK(UPXC(mbfrR, 32, 32, 2) == 200 && UPXC(mbfrR, 32, 32, 1) == 50 && UPXC(mbfrR, 32, 32, 0) == 150,
              "MB5 alpha=1.5 takes the OPAQUE path (raw overwrite EXACTLY)");
    }
    // MB6. DETERMINISM: the full canvas+fg translucent sequence (self-
    // contained state setup - MB5 leaves dirty emission state) rendered
    // twice byte-identical.
    {
        static uint8_t mbfrT1[W * H * 4], mbfrT2[W * H * 4];
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "MB6 albedo rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "MB6 unlit rc");
        // Twin pass 1.
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "MB6 t1 canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB6 t1 canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB6 twin 1 canvas rc");
        CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "MB6 t1 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "MB6 t1 fg alpha rc");
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "MB6 twin 1 fg rc");
        CHECK(nh_composite() == 0, "MB6 twin 1 composite");
        CHECK(nh_copy_pixels(mbfrT1, (size_t)(W * H * 4)) == 0, "MB6 twin 1 copy");
        // Twin pass 2 (identical setup).
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "MB6 t2 canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB6 t2 canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "MB6 twin 2 canvas rc");
        CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "MB6 t2 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "MB6 t2 fg alpha rc");
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "MB6 twin 2 fg rc");
        CHECK(nh_composite() == 0, "MB6 twin 2 composite");
        CHECK(nh_copy_pixels(mbfrT2, (size_t)(W * H * 4)) == 0, "MB6 twin 2 copy");
        int mb6d = 0;
        for (size_t k = 0; k < sizeof(mbfrT1); k++) { if (mbfrT1[k] != mbfrT2[k]) mb6d++; }
        printf("[hdcheck] MB6 determinism framediff=%d\n", mb6d);
        CHECK(mb6d == 0, "MB6 twin sequences byte-identical (determinism)");
        // The MB6 frame must ALSO equal the MB2 reference frame (the same
        // sequence, rebuilt from a dirtier starting state) - cross-section
        // consistency of the oracle.
        int mb6x = 0;
        for (size_t k = 0; k < sizeof(mbfrT); k++) { if (mbfrT[k] != mbfrT1[k]) mb6x++; }
        printf("[hdcheck] MB6 vs MB2 framediff=%d\n", mb6x);
        CHECK(mb6x == 0, "MB6 frame equals the MB2 reference (cross-section oracle consistency)");
    }
    // MB7. terminal hygiene: the counter still at the MB0 baseline (the whole
    // section fired ZERO Path-A errors) + the default material state restored.
    CHECK(nh3d_error_gen() == mbgen0, "MB7 error counter STILL at the MB0 baseline");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "MB7 restore material rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "MB7 restore emission rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "MB7 restore unlit rc");
    CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "MB7 restore alpha rc");

    // ========================================================================
    // SECTION SC (Arc C deepening part 10 / ROUND-136): SKINNING-LANE
    // MATERIALS. Runs LAST (R101-R135 neutrality convention). The R135 lane
    // rendered FLAT albedo with no material inputs; this section witnesses the
    // part-10 landing: fs_skin mirrors the mesh lane's R134 material vocabulary
    // (albedo-factor x atlas texel GATED by nh3d_set_skin_texture, additive
    // emission, unlit bypass) over the engine's SHARED MatU/atlas/sampler
    // handles (the seven-entry bind-group layout), plus the transparent variant
    // (color.a < 1.0 -> src-over blend + depth-write OFF, test retained).
    // SCENE: the standing 256x256 tile atlas (make_atlas: tile 0 RED
    // (255,0,0), tile 2 GRAY (128,128,128), all texel alphas 255) - NO second
    // upload. A two-quad strip (the SL geometry family: 8 verts, perimeter
    // order, single bone0 w=1, identity pose) whose UVs land INSIDE the tiles:
    //   LEFT  uv [0.03,0.09]^2 -> tile 0 RED   (bilinear taps stay in cols/
    //   RIGHT uv [0.27,0.33]^2 -> tile 2 GRAY      rows 7..23 / 68..84 - the
    //                                          uniform-tile margins documented)
    // Both normals (0,0,1); z = 0.4 (SC1-SC4) / 0.1 / 0.5 (SC5 variants via
    // re-setup). The SL scale-only VP (clip.x = 0.4x, clip.y = 0.4y - 0.6):
    // LEFT px [14,24) py [38,51) -> probe (22,45); RIGHT px [39,49] -> probe
    // (44,45). EXACT-ORACLE DESIGN: light (0,0,1) on +Z normals -> lam = 1.0
    // EXACT; the shadow map reset all-lit (SC0) -> sh = 1.0; ambient choices
    // make k exact (0.25+0.75*1 = 1.0; 0.5+0.5*1 = 1.0). Every asserted byte
    // is an integer product of dyadic factors; non-integer products sit >= 0.2
    // from a .5 quantization boundary (margins documented per check).
    // Schedule: SC0 hygiene. SC1 DEGENERATE NEUTRALITY (the default material
    //    state reproduces the pre-part-10 flat-albedo stage's bytes EXACTLY -
    //    THE TEETH: ignore texon (always sample) -> the probes read albedo x
    //    RED instead). SC2 ALBEDO x TEXTURE (gate ON). SC2b degenerate
    //    reference frame (white albedo raw texels). SC3 EMISSION ADDITION +
    //    zero-inertness. SC4 UNLIT BYPASS (flat oracle + light-invariance +
    //    flag-off control + consumed). SC5 ALPHA VARIANT (canvas + src-over +
    //    the ENGINE-proven depth readback pins the no-write + test-retained +
    //    a=1.0 opaque-path parity). SC6 refusal battery + no-mutation.
    // SC7 determinism. SC8 terminal hygiene (counter at baseline + defaults
    //    restored).
    // ========================================================================

    // SC0. hygiene: counter baseline + gi passthrough + the all-lit shadow
    // reset + the standing bias default + the DEFAULT material state + the
    // texture gate explicitly OFF (the default - the witness starts from the
    // documented default regardless of earlier sections' churn).
    int scgen0 = nh3d_error_gen();
    nh_set_gi(1.0f);
    static float sclight0[3] = { 0.25f, 0.25f, 1.0f };   // madeflight's value
    CHECK(nh3d_shadow_set_light_3d(sclight0) == 0, "SC0 shadow all-lit reset rc");
    CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "SC0 bias default restore rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "SC0 material defaults rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "SC0 emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "SC0 unlit off rc");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "SC0 PBR off rc");
    CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "SC0 alpha default rc");
    CHECK(nh3d_set_skin_texture_3d(0) == 0, "SC0 texture gate OFF rc");

    // The strip geometry (built once; SC5 re-setups at other z planes by
    // patching the z column). Single bone0 (w=1 on every vertex), identity
    // inverse-bind + identity pose.
    enum { SCNV = 8, SCNI = 12, SCNJ = 1 };
    static float scverts[SCNV * 8], scattrs[SCNV * 8];
    static float scinvbind[SCNJ * 16];
    static uint16_t scidx[SCNI];
    static float scpose[SCNJ * 16];
    {
        static const float scxs[2][2] = { { -1.4f, -0.6f }, { 0.6f, 1.4f } };
        // UV regions: LEFT -> tile 0 RED [0.03,0.09]; RIGHT -> tile 2 GRAY
        // [0.27,0.33] (taps stay inside the uniform tiles - documented above).
        static const float scuvl[2][2] = { { 0.03f, 0.09f }, { 0.27f, 0.33f } };
        for (int q = 0; q < 2; q++) {
            for (int p = 0; p < 4; p++) {   // PERIMETER order: BL,BR,TR,TL
                int vi = q * 4 + p;
                int cx = (p == 1 || p == 2) ? 1 : 0;
                int ry = (p >= 2) ? 1 : 0;
                scverts[vi * 8 + 0] = scxs[q][cx];
                scverts[vi * 8 + 1] = (float)ry;
                scverts[vi * 8 + 2] = 0.4f;              // SC1-SC4 plane
                scverts[vi * 8 + 3] = 0.0f;
                scverts[vi * 8 + 4] = 0.0f;
                scverts[vi * 8 + 5] = 1.0f;              // normal (0,0,1)
                scverts[vi * 8 + 6] = scuvl[q][cx];
                scverts[vi * 8 + 7] = scuvl[q][ry];
                memset(scattrs + vi * 8, 0, 8 * sizeof(float));
                scattrs[vi * 8] = 1.0f;                  // bone0 w=1
            }
        }
        static const uint16_t scsix[2][6] = { { 0, 1, 2, 0, 2, 3 }, { 4, 5, 6, 4, 6, 7 } };
        for (int q = 0; q < 2; q++) memcpy(scidx + q * 6, scsix[q], 6 * sizeof(uint16_t));
        memset(scinvbind, 0, sizeof(scinvbind));
        scinvbind[0] = scinvbind[5] = scinvbind[10] = scinvbind[15] = 1.0f;
        memset(scpose, 0, sizeof(scpose));
        scpose[0] = scpose[5] = scpose[10] = scpose[15] = 1.0f;   // identity
    }
    // The render params: light (0,0,1) (unit + axis-aligned), the SL scale-only
    // VP, the two probe albedos.
    static float sclightZ[3] = { 0.0f, 0.0f, 1.0f };
    static float sclightX[3] = { 1.0f, 0.0f, 0.0f };
    static float scvp[16];
    memset(scvp, 0, sizeof(scvp));
    scvp[0] = 0.4f; scvp[5] = 0.4f; scvp[10] = 1.0f; scvp[13] = -0.6f; scvp[15] = 1.0f;
    static float scalbSL[4] = { 1.0f, 0.6f, 0.2f, 1.0f };   // SC1 (the SL1 color)
    static float scalbF[4] = { 0.4f, 0.8f, 0.2f, 1.0f };    // SC2/SC5e
    static float scalbW[4] = { 1.0f, 1.0f, 1.0f, 1.0f };    // SC2b/SC3
    static float scalbU[4] = { 0.4f, 0.4f, 0.4f, 1.0f };    // SC4
    static float scalbA[4] = { 0.0f, 0.0f, 0.0f, 0.5f };    // SC5b/d (coverage 0.5)
    // The re-setup pattern (the SL2 precedent): patch the z column, re-seed,
    // re-pose (a re-setup RESETS the pose state - U2 discipline).
    #define SC_ZPATCH(z) for (int vi = 0; vi < SCNV; vi++) scverts[vi * 8 + 2] = (z)

    // SC1. DEGENERATE NEUTRALITY: the DEFAULT material state (texture gate OFF
    // / zero emission / unlit off) reproduces the pre-part-10 flat-albedo
    // stage's bytes EXACTLY: color (1.0,0.6,0.2) x k=(0.25+0.75*1)=1.0 x sh=1.0
    // -> (255,153,51) on BOTH quads (both normals +Z under light Z). THE TEETH:
    // ignore texon (always sample) -> the probes read albedo x RED (255,0,0).
    static uint8_t scfr1[W * H * 4];
    CHECK(nh3d_compute_skin_setup_3d(scverts, SCNV, scattrs, scinvbind, SCNJ, scidx, SCNI) == 0, "SC1 setup rc");
    CHECK(nh3d_compute_skin_pose_3d(scpose, SCNJ) == 0, "SC1 pose rc");
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbSL, sclightZ, 0.25f, 1) == 0, "SC1 render rc");
    CHECK(nh_composite() == 0, "SC1 composite");
    CHECK(nh_copy_pixels(scfr1, (size_t)(W * H * 4)) == 0, "SC1 copy");
    printf("[hdcheck] SC1 left=(%u,%u,%u) right=(%u,%u,%u)\n",
           UPXC(scfr1, 22, 45, 2), UPXC(scfr1, 22, 45, 1), UPXC(scfr1, 22, 45, 0),
           UPXC(scfr1, 44, 45, 2), UPXC(scfr1, 44, 45, 1), UPXC(scfr1, 44, 45, 0));
    CHECK(UPXC(scfr1, 22, 45, 2) == 255 && UPXC(scfr1, 22, 45, 1) == 153 && UPXC(scfr1, 22, 45, 0) == 51 &&
          UPXC(scfr1, 44, 45, 2) == 255 && UPXC(scfr1, 44, 45, 1) == 153 && UPXC(scfr1, 44, 45, 0) == 51,
          "SC1 default-state degeneracy: the SL1-F0 flat-albedo bytes EXACT (255,153,51) both quads - THE TEETH: ignore texon and these read (255,0,0)");

    // SC2. ALBEDO x TEXTURE: gate ON + factor (0.4,0.8,0.2), light Z, ambient
    // 0.5 -> k=1.0 EXACT, sh=1.0. LEFT red x factor = (102,0,0) EXACT-integer;
    // RIGHT gray x factor = (51.2,102.4,25.6) -> (51,102,26) margins
    // 0.2/0.4/0.4 from the .5 boundaries.
    CHECK(nh3d_set_skin_texture_3d(1) == 0, "SC2 texture gate ON rc");
    static uint8_t scfr2[W * H * 4];
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbF, sclightZ, 0.5f, 1) == 0, "SC2 render rc");
    CHECK(nh_composite() == 0, "SC2 composite");
    CHECK(nh_copy_pixels(scfr2, (size_t)(W * H * 4)) == 0, "SC2 copy");
    printf("[hdcheck] SC2 left=(%u,%u,%u) right=(%u,%u,%u)\n",
           UPXC(scfr2, 22, 45, 2), UPXC(scfr2, 22, 45, 1), UPXC(scfr2, 22, 45, 0),
           UPXC(scfr2, 44, 45, 2), UPXC(scfr2, 44, 45, 1), UPXC(scfr2, 44, 45, 0));
    CHECK(UPXC(scfr2, 22, 45, 2) == 102 && UPXC(scfr2, 22, 45, 1) == 0 && UPXC(scfr2, 22, 45, 0) == 0,
          "SC2 albedo x RED texel EXACT (102,0,0 = 0.4x255 integer-exact)");
    CHECK(UPXC(scfr2, 44, 45, 2) == 51 && UPXC(scfr2, 44, 45, 1) == 102 && UPXC(scfr2, 44, 45, 0) == 26,
          "SC2 albedo x GRAY texel (51,102,26; margins 0.2/0.4/0.4)");

    // SC2b. DEGENERATE REFERENCE FRAME: white albedo + zero emission + gate ON
    // -> the raw texels EXACTLY (the additive-inertness reference for SC3).
    static uint8_t scfr2b[W * H * 4];
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbW, sclightZ, 0.5f, 1) == 0, "SC2b render rc");
    CHECK(nh_composite() == 0, "SC2b composite");
    CHECK(nh_copy_pixels(scfr2b, (size_t)(W * H * 4)) == 0, "SC2b copy");
    CHECK(UPXC(scfr2b, 22, 45, 2) == 255 && UPXC(scfr2b, 22, 45, 1) == 0 && UPXC(scfr2b, 22, 45, 0) == 0 &&
          UPXC(scfr2b, 44, 45, 2) == 128 && UPXC(scfr2b, 44, 45, 1) == 128 && UPXC(scfr2b, 44, 45, 0) == 128,
          "SC2b degenerate raw texels EXACT (red/gray tiles)");

    // SC3. EMISSION ADDITION: white albedo + (51,63,51)/255 emission ->
    // integer byte additions over the lit (= texel at k=1) result. The GRAY
    // probe is fully unclamped (179,191,179 - the per-channel addition proof);
    // the RED probe clamps its 255 channel (the documented UNORM clamp class -
    // the unclamped channels still pin the addition). Then the ZERO override
    // must equal the SC2b frame BYTE-IDENTICALLY (additive inertness).
    CHECK(nh3d_set_material_emission_3d(51.0f / 255.0f, 63.0f / 255.0f, 51.0f / 255.0f) == 0, "SC3 emission set rc");
    static uint8_t scfr3[W * H * 4];
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbW, sclightZ, 0.5f, 1) == 0, "SC3 render rc");
    CHECK(nh_composite() == 0, "SC3 composite");
    CHECK(nh_copy_pixels(scfr3, (size_t)(W * H * 4)) == 0, "SC3 copy");
    printf("[hdcheck] SC3 gray=(%u,%u,%u) red=(%u,%u,%u)\n",
           UPXC(scfr3, 44, 45, 2), UPXC(scfr3, 44, 45, 1), UPXC(scfr3, 44, 45, 0),
           UPXC(scfr3, 22, 45, 2), UPXC(scfr3, 22, 45, 1), UPXC(scfr3, 22, 45, 0));
    CHECK(UPXC(scfr3, 44, 45, 2) == 179 && UPXC(scfr3, 44, 45, 1) == 191 && UPXC(scfr3, 44, 45, 0) == 179,
          "SC3 emission ADDS per channel (gray 179,191,179 unclamped EXACT)");
    CHECK(UPXC(scfr3, 22, 45, 2) == 255 && UPXC(scfr3, 22, 45, 1) == 63 && UPXC(scfr3, 22, 45, 0) == 51,
          "SC3 red tile clamp documented (255,63,51)");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "SC3 emission zero rc");
    {
        static uint8_t scfr3z[W * H * 4];
        CHECK(nh3d_compute_skin_render_3d(scvp, scalbW, sclightZ, 0.5f, 1) == 0, "SC3 zero-override draw rc");
        CHECK(nh_composite() == 0, "SC3 zero-override composite");
        CHECK(nh_copy_pixels(scfr3z, (size_t)(W * H * 4)) == 0, "SC3 zero-override copy");
        int sc3z = 0;
        for (size_t k = 0; k < sizeof(scfr3z); k++) { if (scfr3z[k] != scfr2b[k]) sc3z++; }
        printf("[hdcheck] SC3 zero-emission framediff=%d\n", sc3z);
        CHECK(sc3z == 0, "SC3 zero-emission override BYTE-IDENTICAL to the SC2b frame (additive inertness)");
    }

    // SC4. UNLIT BYPASS: albedo (0.4,0.4,0.4) + unlit ON -> the flat
    // factor x texel oracle under BOTH lights (LIGHT-DIRECTION INVARIANCE:
    // lighting AND shadow bypassed - framediff 0), then the flag-OFF control
    // under light X (lam = 0 -> k = 0.5 EXACT: halved products) which must
    // DIFFER from the unlit frame (the flag is CONSUMED, not inert).
    CHECK(nh3d_set_material_unlit_3d(1) == 0, "SC4 unlit on rc");
    static uint8_t scfr4a[W * H * 4], scfr4b[W * H * 4];
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbU, sclightZ, 0.5f, 1) == 0, "SC4 unlit draw 1 rc");
    CHECK(nh_composite() == 0, "SC4 unlit composite 1");
    CHECK(nh_copy_pixels(scfr4a, (size_t)(W * H * 4)) == 0, "SC4 unlit copy 1");
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbU, sclightX, 0.5f, 1) == 0, "SC4 unlit draw 2 rc");
    CHECK(nh_composite() == 0, "SC4 unlit composite 2");
    CHECK(nh_copy_pixels(scfr4b, (size_t)(W * H * 4)) == 0, "SC4 unlit copy 2");
    int sc4u = 0;
    for (size_t k = 0; k < sizeof(scfr4a); k++) { if (scfr4a[k] != scfr4b[k]) sc4u++; }
    printf("[hdcheck] SC4 unlit light-invariance framediff=%d\n", sc4u);
    CHECK(sc4u == 0, "SC4 unlit LIGHT-DIRECTION INVARIANCE (byte-identical across lights)");
    printf("[hdcheck] SC4 left=(%u,%u,%u) right=(%u,%u,%u)\n",
           UPXC(scfr4a, 22, 45, 2), UPXC(scfr4a, 22, 45, 1), UPXC(scfr4a, 22, 45, 0),
           UPXC(scfr4a, 44, 45, 2), UPXC(scfr4a, 44, 45, 1), UPXC(scfr4a, 44, 45, 0));
    CHECK(UPXC(scfr4a, 22, 45, 2) == 102 && UPXC(scfr4a, 22, 45, 1) == 0 && UPXC(scfr4a, 22, 45, 0) == 0 &&
          UPXC(scfr4a, 44, 45, 2) == 51 && UPXC(scfr4a, 44, 45, 1) == 51 && UPXC(scfr4a, 44, 45, 0) == 51,
          "SC4 unlit flat albedo x texture EXACT (102,0,0)/(51,51,51; gray margin 0.2)");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "SC4 unlit off rc");
    {
        static uint8_t scfr4c[W * H * 4];
        CHECK(nh3d_compute_skin_render_3d(scvp, scalbU, sclightX, 0.5f, 1) == 0, "SC4 control draw rc");
        CHECK(nh_composite() == 0, "SC4 control composite");
        CHECK(nh_copy_pixels(scfr4c, (size_t)(W * H * 4)) == 0, "SC4 control copy");
        CHECK(UPXC(scfr4c, 22, 45, 2) == 51 && UPXC(scfr4c, 22, 45, 1) == 0 && UPXC(scfr4c, 22, 45, 0) == 0 &&
              UPXC(scfr4c, 44, 45, 2) == 26 && UPXC(scfr4c, 44, 45, 1) == 26 && UPXC(scfr4c, 44, 45, 0) == 26,
              "SC4 flag-off control k=0.5 EXACT (51,0,0)/(26,26,26; margin 0.4)");
        int sc4c = 0;
        for (size_t k = 0; k < sizeof(scfr4a); k++) { if (scfr4a[k] != scfr4c[k]) sc4c++; }
        CHECK(sc4c > 0, "SC4 FLAG CONSUMED: unlit-on differs from unlit-off under the same light");
    }

    // SC5. ALPHA VARIANT. SC5a: the mesh-lane full-screen canvas quad at
    // z=0.25 (opaque binary path - matu alpha 1.0), unlit black albedo +
    // emission (100,100,100)/255 -> flat (100,100,100) over the whole frame
    // (the MB2 canvas pattern on the mesh lane). SC5b: the strip RE-SETUP at
    // z=0.1 (CLOSER than the canvas) rendered through the TRANSPARENT variant
    // (color.a = 0.5 -> the selection rule routes it) with unlit black albedo
    // + emission (200,50,150)/255 -> src-over (150,75,125) EXACT-integer over
    // the canvas (dyadic coverage 0.5; the atlas texel alphas are 255 so
    // cov = 0.5 x 1.0 EXACT). SC5c: the ENGINE-proven depth readback pins the
    // NO-WRITE (the overlap depth stays the canvas's 0.25 EXACT - THE TEETH:
    // a depth-writing variant reads 0.1). SC5d: TEST RETAINED - the strip at
    // z=0.5 (FARTHER) is rejected by the retained Less test (the frame is
    // unchanged - self-referential snapshot). SC5e: OPAQUE-PATH PARITY -
    // color.a = 1.0 keeps the binary pipeline (the SC2 shaded bytes reproduce
    // on a fresh clear-first draw).
    static const float scq25[4 * 8] = {
        -1.0f,  1.0f, 0.25f,  0.0f, 0.0f, 1.0f,  0.0f, 0.0f,
         1.0f,  1.0f, 0.25f,  0.0f, 0.0f, 1.0f,  1.0f, 0.0f,
         1.0f, -1.0f, 0.25f,  0.0f, 0.0f, 1.0f,  1.0f, 1.0f,
        -1.0f, -1.0f, 0.25f,  0.0f, 0.0f, 1.0f,  0.0f, 1.0f,
    };
    static float scvid[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 };
    // SC5a: the canvas (mesh lane; the matu state drives its unlit flat color).
    CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "SC5a canvas albedo rc");
    CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "SC5a canvas emission rc");
    CHECK(nh3d_set_material_unlit_3d(1) == 0, "SC5a canvas unlit rc");
    CHECK(nh3d_draw_mesh_list_3d(scq25, 4, maiidx, 6, mavo, mavn, maioff, macnt, 1,
                                 scvid, sclightZ, 0.5f, 1) == 0, "SC5a canvas draw rc");
    CHECK(nh_composite() == 0, "SC5a canvas composite");
    static uint8_t scfr5a[W * H * 4];
    CHECK(nh_copy_pixels(scfr5a, (size_t)(W * H * 4)) == 0, "SC5a canvas copy");
    CHECK(UPXC(scfr5a, 32, 32, 2) == 100 && UPXC(scfr5a, 32, 32, 1) == 100 && UPXC(scfr5a, 32, 32, 0) == 100,
          "SC5a canvas flat (100,100,100) EXACT");
    // SC5b: the translucent strip over the canvas (clear_first=0 loads).
    SC_ZPATCH(0.1f);
    CHECK(nh3d_compute_skin_setup_3d(scverts, SCNV, scattrs, scinvbind, SCNJ, scidx, SCNI) == 0, "SC5b re-setup rc");
    CHECK(nh3d_compute_skin_pose_3d(scpose, SCNJ) == 0, "SC5b pose rc");
    CHECK(nh3d_set_material_emission_3d(200.0f / 255.0f, 50.0f / 255.0f, 150.0f / 255.0f) == 0, "SC5b fg emission rc");
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbA, sclightZ, 0.5f, 0) == 0, "SC5b fg draw rc");
    CHECK(nh_composite() == 0, "SC5b fg composite");
    static uint8_t scfr5b[W * H * 4];
    CHECK(nh_copy_pixels(scfr5b, (size_t)(W * H * 4)) == 0, "SC5b fg copy");
    printf("[hdcheck] SC5b left=(%u,%u,%u) right=(%u,%u,%u)\n",
           UPXC(scfr5b, 22, 45, 2), UPXC(scfr5b, 22, 45, 1), UPXC(scfr5b, 22, 45, 0),
           UPXC(scfr5b, 44, 45, 2), UPXC(scfr5b, 44, 45, 1), UPXC(scfr5b, 44, 45, 0));
    CHECK(UPXC(scfr5b, 22, 45, 2) == 150 && UPXC(scfr5b, 22, 45, 1) == 75 && UPXC(scfr5b, 22, 45, 0) == 125 &&
          UPXC(scfr5b, 44, 45, 2) == 150 && UPXC(scfr5b, 44, 45, 1) == 75 && UPXC(scfr5b, 44, 45, 0) == 125,
          "SC5b translucent src-over oracle (150,75,125) EXACT over the (100,100,100) canvas (dyadic coverage 0.5)");
    // SC5c: the depth NO-WRITE pin (the ENGINE's proven readback entry).
    {
        static float scdr[W * H];
        int scnr = nh3d_depth_readback_3d(scdr, (uint64_t)(W * H));
        CHECK(scnr == W * H, "SC5c depth readback count");
        printf("[hdcheck] SC5c depth left=%.9g right=%.9g bg=%.9g\n",
               (double)scdr[45 * W + 22], (double)scdr[45 * W + 44], (double)scdr[2 * W + 2]);
        CHECK(scdr[45 * W + 22] == 0.25f && scdr[45 * W + 44] == 0.25f && scdr[2 * W + 2] == 0.25f,
              "SC5c translucent draw leaves depth EXACTLY 0.25 (the canvas's write survived - THE TEETH: a depth-writing variant reads 0.1)");
    }
    // SC5d: TEST RETAINED - the strip at z=0.5 (FARTHER than the canvas's
    // 0.25) is rejected by the retained Less test: the frame is UNCHANGED
    // (self-referential snapshot vs the SC5b frame).
    SC_ZPATCH(0.5f);
    CHECK(nh3d_compute_skin_setup_3d(scverts, SCNV, scattrs, scinvbind, SCNJ, scidx, SCNI) == 0, "SC5d re-setup rc");
    CHECK(nh3d_compute_skin_pose_3d(scpose, SCNJ) == 0, "SC5d pose rc");
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbA, sclightZ, 0.5f, 0) == 0, "SC5d far-strip draw rc");
    CHECK(nh_composite() == 0, "SC5d far-strip composite");
    {
        static uint8_t scfr5d[W * H * 4];
        CHECK(nh_copy_pixels(scfr5d, (size_t)(W * H * 4)) == 0, "SC5d copy");
        int sc5d = 0;
        for (size_t k = 0; k < sizeof(scfr5d); k++) { if (scfr5d[k] != scfr5b[k]) sc5d++; }
        printf("[hdcheck] SC5d far-strip framediff=%d\n", sc5d);
        CHECK(sc5d == 0, "SC5d far translucent OCCLUDED by the near canvas depth writer (test RETAINED on the variant)");
    }
    // SC5e: OPAQUE-PATH PARITY - restore the lit material state, re-setup at
    // z=0.1, render color.a = 1.0 (the selection rule keeps the BINARY
    // pipeline): the SC2 shaded bytes reproduce. clear_first=1 (a FRESH strip
    // draw - the canvas is incidental to the parity claim; the fresh draw also
    // keeps SC6/SC7's redraws depth-clean: a loaded-depth redraw would have
    // the strip's own 0.1 write reject its fragments via strict Less).
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "SC5e emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "SC5e unlit off rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "SC5e material defaults rc");
    SC_ZPATCH(0.1f);
    CHECK(nh3d_compute_skin_setup_3d(scverts, SCNV, scattrs, scinvbind, SCNJ, scidx, SCNI) == 0, "SC5e re-setup rc");
    CHECK(nh3d_compute_skin_pose_3d(scpose, SCNJ) == 0, "SC5e pose rc");
    CHECK(nh3d_compute_skin_render_3d(scvp, scalbF, sclightZ, 0.5f, 1) == 0, "SC5e opaque-parity draw rc");
    CHECK(nh_composite() == 0, "SC5e opaque-parity composite");
    static uint8_t scfr5e[W * H * 4];
    CHECK(nh_copy_pixels(scfr5e, (size_t)(W * H * 4)) == 0, "SC5e copy");
    CHECK(UPXC(scfr5e, 22, 45, 2) == 102 && UPXC(scfr5e, 22, 45, 1) == 0 && UPXC(scfr5e, 22, 45, 0) == 0 &&
          UPXC(scfr5e, 44, 45, 2) == 51 && UPXC(scfr5e, 44, 45, 1) == 102 && UPXC(scfr5e, 44, 45, 0) == 26,
          "SC5e a=1.0 opaque-path parity: the SC2 shaded bytes EXACT (selection rule never routes a=1.0 to the variant)");

    // SC6. REFUSAL BATTERY + behavioral no-mutation: enabled outside {0,1} /
    // NULL host refuse closed; a refusal mutates nothing (the next draw with
    // the standing state is byte-identical to the SC5e frame).
    CHECK(nh3d_set_skin_texture_3d(2) == 1, "SC6 enabled=2 REFUSED");
    CHECK(nh3d_set_skin_texture_3d(-1) == 1, "SC6 enabled=-1 REFUSED");
    CHECK(nh3d_set_skin_texture(NULL, 1) == 1, "SC6 NULL host core REFUSED");
    {
        static uint8_t scfr6[W * H * 4];
        CHECK(nh3d_compute_skin_render_3d(scvp, scalbF, sclightZ, 0.5f, 1) == 0, "SC6 post-refusal draw rc");
        CHECK(nh_composite() == 0, "SC6 post-refusal composite");
        CHECK(nh_copy_pixels(scfr6, (size_t)(W * H * 4)) == 0, "SC6 post-refusal copy");
        int sc6 = 0;
        for (size_t k = 0; k < sizeof(scfr6); k++) { if (scfr6[k] != scfr5e[k]) sc6++; }
        printf("[hdcheck] SC6 refusal no-mutation framediff=%d\n", sc6);
        CHECK(sc6 == 0, "SC6 refusals left the render byte-identical (no mutation)");
    }

    // SC7. DETERMINISM: twin renders of the same state byte-identical.
    {
        static uint8_t scfr7a[W * H * 4], scfr7b[W * H * 4];
        CHECK(nh3d_compute_skin_render_3d(scvp, scalbF, sclightZ, 0.5f, 1) == 0, "SC7 twin 1 rc");
        CHECK(nh_composite() == 0, "SC7 twin 1 composite");
        CHECK(nh_copy_pixels(scfr7a, (size_t)(W * H * 4)) == 0, "SC7 twin 1 copy");
        CHECK(nh3d_compute_skin_render_3d(scvp, scalbF, sclightZ, 0.5f, 1) == 0, "SC7 twin 2 rc");
        CHECK(nh_composite() == 0, "SC7 twin 2 composite");
        CHECK(nh_copy_pixels(scfr7b, (size_t)(W * H * 4)) == 0, "SC7 twin 2 copy");
        int sc7 = 0;
        for (size_t k = 0; k < sizeof(scfr7a); k++) { if (scfr7a[k] != scfr7b[k]) sc7++; }
        printf("[hdcheck] SC7 determinism framediff=%d\n", sc7);
        CHECK(sc7 == 0, "SC7 twin renders byte-identical (determinism)");
    }

    // SC8. terminal hygiene: the counter still at the SC0 baseline (the whole
    // section fired ZERO Path-A errors) + the default material state restored
    // (the texture gate OFF - the documented default).
    CHECK(nh3d_error_gen() == scgen0, "SC8 error counter STILL at the SC0 baseline");
    CHECK(nh3d_set_skin_texture_3d(0) == 0, "SC8 restore texture gate rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "SC8 restore material rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "SC8 restore emission rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "SC8 restore unlit rc");
    CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "SC8 restore alpha rc");

    // SECTION ST (Arc C part 11): GPU-lane SLOT TEXTURES - the import arc's
    // top remaining item (the R136 CPU-arm consumption vocabulary mirrored
    // GPU-side). The mesh lane's layouts carry bindings 7/8/9 (MR/OCC/EMI);
    // fs_mesh/fs_mesh_alpha consume OCC (ambient-floor scaling) + EMI
    // (emission multiply); fs_mesh_pbr additionally consumes MR per-texel
    // (metallic = B, roughness = G). SCENE: the standing MA quad + atlas
    // (tile 0 RED / tile 1 BLUE / tile 2 GRAY at probes (4,4)/(12,4)/(20,4))
    // for the Lambert-family witnesses; the Q scene (qwv/qvp - camera
    // (0,0,7) closed-form extraction) for the PBR witnesses. EXACT-ORACLE
    // DESIGN (the MA/MB discipline extended): light (0,0,1) -> lam = 1.0
    // EXACT; ambient 0.5 -> k = ao*0.5 + 0.5; shadow all-lit (ST0 reset) ->
    // sh = 1.0; slot textures are 256x256 band-structured PNG-free fills
    // whose probe texels sit >= 14 texels inside their bands (bilinear taps
    // never mix bands). Expected bytes are round-to-nearest of ideal values;
    // every asserted value sits >= 0.2 from a .5 quantization boundary OR is
    // an exact integer/dyadic product (margins documented per check; ulp
    // exposure ~1e-4). The NRM deferral (no tangents) is pinned at the API
    // surface by the ST6 refusal battery (kind 1 refuses closed).
    int stgen0 = nh3d_error_gen();
    nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
    CHECK(nh3d_shadow_set_light_3d(madeflight) == 0, "ST0 shadow all-lit reset rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "ST0 material defaults rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "ST0 emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "ST0 unlit off rc");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "ST0 PBR off rc");
    CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "ST0 alpha default rc");
    CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "ST0 strength default rc");
    // Idempotent clears on the already-default kinds (rc 0, NO work - the
    // view-equality short-circuit).
    CHECK(nh3d_clear_slot_texture_3d(0) == 0, "ST0 clear MR idempotent rc");
    CHECK(nh3d_clear_slot_texture_3d(2) == 0, "ST0 clear OCC idempotent rc");
    CHECK(nh3d_clear_slot_texture_3d(3) == 0, "ST0 clear EMI idempotent rc");
    // ST0. BASELINE DEGENERATION under the slot machinery: the default state
    // (white slots) renders the raw texels EXACTLY - the extended layout is
    // invisible to no-slot consumers (the harness-level neutrality witness;
    // the demo's slot-neutrality twin).
    static uint8_t stfr0[W * H * 4];
    {
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST0 baseline draw rc");
        CHECK(nh_composite() == 0, "ST0 baseline composite");
        CHECK(nh_copy_pixels(stfr0, (size_t)(W * H * 4)) == 0, "ST0 baseline copy");
        CHECK(UPXC(stfr0, 4, 4, 2) == 255 && UPXC(stfr0, 4, 4, 1) == 0 && UPXC(stfr0, 4, 4, 0) == 0 &&
              UPXC(stfr0, 12, 4, 2) == 0 && UPXC(stfr0, 12, 4, 1) == 0 && UPXC(stfr0, 12, 4, 0) == 255 &&
              UPXC(stfr0, 20, 4, 2) == 128 && UPXC(stfr0, 20, 4, 1) == 128 && UPXC(stfr0, 20, 4, 0) == 128,
              "ST0 default-state degeneration: raw texels EXACT under the slot machinery");
    }
    // ST1. OCC AMBIENT-FLOOR SCALING (exact): the checker OCC texture (band A
    // r=0 -> ao = 1 + (0-1)*0.5 = 0.5 EXACTLY; band B r=255 -> ao = 1.0) at
    // strength 0.5 scales the AMBIENT floor only: probe 1 (RED tile) k =
    // 0.5*0.5 + 0.5*1 = 0.75 -> (191.25 -> 191, margin 0.25 from the .5
    // boundary, round-to-nearest); probe 2 (BLUE, ao=1) k = 1 -> (0,0,255)
    // EXACT; probe 3 (GRAY, ao=0.5) k = 0.75 -> (96,96,96) EXACT (dyadic).
    static uint8_t st_occ1[256 * 256 * 4];
    static uint8_t st_occ_u[256 * 256 * 4];
    static uint8_t st_emi[256 * 256 * 4];
    static uint8_t st_mr[256 * 256 * 4];
    static uint8_t st_mrw[256 * 256 * 4];
    make_slot_bands(st_occ1, 0, 0, 0, 255, 255, 255, 0, 0, 0, 255, 255, 255);
    make_slot_solid(st_occ_u, 0, 0, 0);
    make_slot_bands(st_emi, 64, 64, 64, 32, 32, 32, 16, 16, 16, 255, 255, 255);
    make_slot_mr_split(st_mr);
    make_slot_solid(st_mrw, 0, 255, 255);
    {
        CHECK(nh3d_set_slot_texture_3d(2, st_occ1, 256, 256) == 0, "ST1 OCC upload rc");
        CHECK(nh3d_set_material_occ_strength_3d(0.5f) == 0, "ST1 strength 0.5 rc");
        static uint8_t stfr1[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST1 draw rc");
        CHECK(nh_composite() == 0, "ST1 composite");
        CHECK(nh_copy_pixels(stfr1, (size_t)(W * H * 4)) == 0, "ST1 copy");
        CHECK(UPXC(stfr1, 4, 4, 2) == 191 && UPXC(stfr1, 4, 4, 1) == 0 && UPXC(stfr1, 4, 4, 0) == 0 &&
              UPXC(stfr1, 12, 4, 2) == 0 && UPXC(stfr1, 12, 4, 1) == 0 && UPXC(stfr1, 12, 4, 0) == 255 &&
              UPXC(stfr1, 20, 4, 2) == 96 && UPXC(stfr1, 20, 4, 1) == 96 && UPXC(stfr1, 20, 4, 0) == 96,
              "ST1 OCC ambient-scaling EXACT (191,0,0)@0.25-margin / (0,0,255) / (96,96,96)");
        int st1d = 0;
        for (size_t k = 0; k < sizeof(stfr1); k++) { if (stfr0[k] != stfr1[k]) st1d++; }
        printf("[hdcheck] ST1 OCC-vs-baseline framediff=%d\n", st1d);
        CHECK(st1d > 0, "ST1 OCC texture CONSUMED (frame differs from the white-default baseline)");
    }
    // ST1b. DIRECT-LIGHT-NOT-OCCLUDED (the R136 CPU-arm anchor precedent):
    // ambient ZERO -> k = ao*0 + 1*lam = lam REGARDLESS of ao - the occluded
    // band renders the raw texel EXACTLY (the direct term never sees the
    // occlusion factor).
    {
        static uint8_t stfr1b[W * H * 4];
        CHECK(MA_DRAW(malA, 0.0f) == 0, "ST1b draw rc");
        CHECK(nh_composite() == 0, "ST1b composite");
        CHECK(nh_copy_pixels(stfr1b, (size_t)(W * H * 4)) == 0, "ST1b copy");
        CHECK(UPXC(stfr1b, 4, 4, 2) == 255 && UPXC(stfr1b, 4, 4, 1) == 0 && UPXC(stfr1b, 4, 4, 0) == 0,
              "ST1b ambient-zero: the occluded band renders the raw texel EXACTLY (direct light unoccluded)");
    }
    // ST2. EMI MULTIPLY (exact, per-channel) + UNLIT SURVIVAL: the EMI texture
    // (band A (64,64,64) / band B (32,32,32) / band C (16,16,16)) multiplies
    // the emission factors (1,1,1) over the lit result; OCC cleared (ao=1,
    // k=1). Probe 1 (RED): (255,0,0)+(64,64,64) -> R saturates (319 -> 255
    // EXACT clamp), G/B = 64 EXACT (the per-channel proof). Probe 2 (BLUE):
    // (0,0,255)+(32,32,32) -> (32,32,255) (B saturates). Probe 3 (GRAY):
    // (128,128,128)+(16,16,16) -> (144,144,144) EXACT-integer. Unlit survival
    // under malB (lam=0) at the GRAY probe (every value an exact integer - no
    // .5 boundary anywhere): the LIT frame is 0.5*texel + emi -> 64+16 =
    // (80,80,80) EXACT; the UNLIT frame drops the lighting term -> 128+16 =
    // (144,144,144) EXACT - the two DIFFER (flag consumed) and the unlit
    // frame carries the multiplied emission (EMI survives unlit - emission is
    // not a light). (The demo's slot-emi-lit BL probe pins the black-texel
    // zeroing class; this section stays boundary-free.)
    {
        CHECK(nh3d_clear_slot_texture_3d(2) == 0, "ST2 OCC clear rc");
        CHECK(nh3d_set_slot_texture_3d(3, st_emi, 256, 256) == 0, "ST2 EMI upload rc");
        CHECK(nh3d_set_material_emission_3d(1.0f, 1.0f, 1.0f) == 0, "ST2 emission rc");
        static uint8_t stfr2[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST2 lit draw rc");
        CHECK(nh_composite() == 0, "ST2 lit composite");
        CHECK(nh_copy_pixels(stfr2, (size_t)(W * H * 4)) == 0, "ST2 lit copy");
        CHECK(UPXC(stfr2, 4, 4, 2) == 255 && UPXC(stfr2, 4, 4, 1) == 64 && UPXC(stfr2, 4, 4, 0) == 64 &&
              UPXC(stfr2, 12, 4, 2) == 32 && UPXC(stfr2, 12, 4, 1) == 32 && UPXC(stfr2, 12, 4, 0) == 255 &&
              UPXC(stfr2, 20, 4, 2) == 144 && UPXC(stfr2, 20, 4, 1) == 144 && UPXC(stfr2, 20, 4, 0) == 144,
              "ST2 EMI multiply EXACT (255,64,64) / (32,32,255) / (144,144,144)");
        // Unlit survival pair under malB (lam = 0 EXACT) at the GRAY probe.
        static uint8_t stfr2a[W * H * 4], stfr2b[W * H * 4];
        CHECK(MA_DRAW(malB, 0.5f) == 0, "ST2 lit-malB draw rc");
        CHECK(nh_composite() == 0, "ST2 lit-malB composite");
        CHECK(nh_copy_pixels(stfr2a, (size_t)(W * H * 4)) == 0, "ST2 lit-malB copy");
        CHECK(UPXC(stfr2a, 20, 4, 2) == 80 && UPXC(stfr2a, 20, 4, 1) == 80 && UPXC(stfr2a, 20, 4, 0) == 80,
              "ST2 lit-malB k=0.5 EXACT (80,80,80) - 64+16 integer");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "ST2 unlit on rc");
        CHECK(MA_DRAW(malB, 0.5f) == 0, "ST2 unlit-malB draw rc");
        CHECK(nh_composite() == 0, "ST2 unlit-malB composite");
        CHECK(nh_copy_pixels(stfr2b, (size_t)(W * H * 4)) == 0, "ST2 unlit-malB copy");
        CHECK(UPXC(stfr2b, 20, 4, 2) == 144 && UPXC(stfr2b, 20, 4, 1) == 144 && UPXC(stfr2b, 20, 4, 0) == 144,
              "ST2 unlit-malB EXACT (144,144,144) - EMI multiply SURVIVES unlit");
        int st2d = 0;
        for (size_t k = 0; k < sizeof(stfr2a); k++) { if (stfr2a[k] != stfr2b[k]) st2d++; }
        printf("[hdcheck] ST2 unlit-vs-lit framediff=%d\n", st2d);
        CHECK(st2d > 0, "ST2 FLAG CONSUMED: unlit differs from lit under the same light");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "ST2 unlit off rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "ST2 emission zero rc");
        CHECK(nh3d_clear_slot_texture_3d(3) == 0, "ST2 EMI clear rc");
    }
    // ST3. MR PER-TEXEL CONSUMPTION (the PBR variant; the Q scene - camera
    // (0,0,7) closed-form extraction, quad UV footprint [0.5,0.625] -> slot
    // texel x [128,160); the split at 144 puts probe (26,32) ~texel 137 in
    // the metal-smooth half and probe (38,32) ~texel 153 in the
    // dielectric-rough half, taps pure). (a) The BINARY stage PROVABLY
    // IGNORES the MR texture (framediff 0 bound vs cleared). (b) The PBR
    // variant CONSUMES it per-texel (framediff > 0 bound vs cleared AND the
    // bound frame's two probes DIFFER - the divergence is SPATIAL). (c) The
    // white-equivalent MR (B=G=255 -> m/r = factor x 1.0 IEEE-exactly) renders
    // byte-identically to the cleared default (framediff 0 - the setter
    // lifecycle's neutrality). (d) OCC under PBR scales the additive ambient
    // FLOOR only (directional: every channel <= the cleared twin, at least
    // one strictly darker - base*(ao*amb) halves while the GGX kernel never
    // sees ao).
    {
        static uint8_t stfr3a[W * H * 4], stfr3b[W * H * 4];
        CHECK(nh3d_set_material_3d(0.7f, 0.2f, 0.4f, 1.0f, 1.0f) == 0, "ST3 albedo/mf/rf rc");
        // (a) binary-ignore: bound vs cleared under the BINARY pipeline.
        CHECK(nh3d_set_slot_texture_3d(0, st_mr, 256, 256) == 0, "ST3a MR upload rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST3a bound draw rc");
        CHECK(nh_composite() == 0, "ST3a bound composite");
        CHECK(nh_copy_pixels(stfr3a, (size_t)(W * H * 4)) == 0, "ST3a bound copy");
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "ST3a MR clear rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST3a cleared draw rc");
        CHECK(nh_composite() == 0, "ST3a cleared composite");
        CHECK(nh_copy_pixels(stfr3b, (size_t)(W * H * 4)) == 0, "ST3a cleared copy");
        int st3ad = 0;
        for (size_t k = 0; k < sizeof(stfr3a); k++) { if (stfr3a[k] != stfr3b[k]) st3ad++; }
        printf("[hdcheck] ST3a binary-MR-ignore framediff=%d\n", st3ad);
        CHECK(st3ad == 0, "ST3a binary stage PROVABLY IGNORES the MR texture");
        // (b) PBR-consumes: bound vs cleared under the knob + spatial split.
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "ST3b PBR on rc");
        CHECK(nh3d_set_slot_texture_3d(0, st_mr, 256, 256) == 0, "ST3b MR upload rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST3b bound draw rc");
        CHECK(nh_composite() == 0, "ST3b bound composite");
        CHECK(nh_copy_pixels(stfr3a, (size_t)(W * H * 4)) == 0, "ST3b bound copy");
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "ST3b MR clear rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST3b cleared draw rc");
        CHECK(nh_composite() == 0, "ST3b cleared composite");
        CHECK(nh_copy_pixels(stfr3b, (size_t)(W * H * 4)) == 0, "ST3b cleared copy");
        int st3bd = 0;
        for (size_t k = 0; k < sizeof(stfr3a); k++) { if (stfr3a[k] != stfr3b[k]) st3bd++; }
        int st3bsp = (UPXC(stfr3a, 26, 32, 2) != UPXC(stfr3a, 38, 32, 2)) ||
                     (UPXC(stfr3a, 26, 32, 1) != UPXC(stfr3a, 38, 32, 1)) ||
                     (UPXC(stfr3a, 26, 32, 0) != UPXC(stfr3a, 38, 32, 0));
        printf("[hdcheck] ST3b PBR-MR-consumes framediff=%d spatial=%d tl=(%d,%d,%d) tr=(%d,%d,%d)\n",
               st3bd, st3bsp,
               UPXC(stfr3a, 26, 32, 2), UPXC(stfr3a, 26, 32, 1), UPXC(stfr3a, 26, 32, 0),
               UPXC(stfr3a, 38, 32, 2), UPXC(stfr3a, 38, 32, 1), UPXC(stfr3a, 38, 32, 0));
        CHECK(st3bd > 0, "ST3b PBR variant CONSUMES the MR texture (bound differs from cleared)");
        CHECK(st3bsp, "ST3b the divergence is SPATIAL (metal-smooth vs dielectric-rough probes differ - per-texel, not uniform)");
        // (c) white-equivalent neutrality: solid (0,255,255) x flat factors ==
        // the cleared default (factor x 1.0 IEEE-exactly).
        CHECK(nh3d_set_slot_texture_3d(0, st_mrw, 256, 256) == 0, "ST3c white-equiv MR upload rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST3c draw rc");
        CHECK(nh_composite() == 0, "ST3c composite");
        CHECK(nh_copy_pixels(stfr3a, (size_t)(W * H * 4)) == 0, "ST3c copy");
        int st3cd = 0;
        for (size_t k = 0; k < sizeof(stfr3b); k++) { if (stfr3b[k] != stfr3a[k]) st3cd++; }
        printf("[hdcheck] ST3c white-equiv neutrality framediff=%d\n", st3cd);
        CHECK(st3cd == 0, "ST3c white-equivalent MR (B=G=255) x flat factors == cleared default EXACTLY");
        // (d) OCC under PBR: the ambient floor halves (directional witness).
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "ST3d MR clear rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 1.0f, 1.0f) == 0, "ST3d albedo white rc");
        CHECK(nh3d_set_slot_texture_3d(2, st_occ_u, 256, 256) == 0, "ST3d OCC upload rc");
        CHECK(nh3d_set_material_occ_strength_3d(0.5f) == 0, "ST3d strength 0.5 rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST3d OCC-bound draw rc");
        CHECK(nh_composite() == 0, "ST3d OCC-bound composite");
        CHECK(nh_copy_pixels(stfr3a, (size_t)(W * H * 4)) == 0, "ST3d OCC-bound copy");
        CHECK(nh3d_clear_slot_texture_3d(2) == 0, "ST3d OCC clear rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST3d cleared draw rc");
        CHECK(nh_composite() == 0, "ST3d cleared composite");
        CHECK(nh_copy_pixels(stfr3b, (size_t)(W * H * 4)) == 0, "ST3d cleared copy");
        int st3dd = 0, st3dle = 1;   // d = framediff; le = every channel <= twin
        for (size_t k = 0; k < sizeof(stfr3a); k++) {
            if (stfr3a[k] != stfr3b[k]) st3dd++;
            if (stfr3a[k] > stfr3b[k]) st3dle = 0;
        }
        int st3dlT = 0;   // at least one channel strictly darker somewhere
        for (size_t k = 0; k < sizeof(stfr3a); k++) { if (stfr3a[k] < stfr3b[k]) { st3dlT = 1; break; } }
        printf("[hdcheck] ST3d PBR-OCC directional framediff=%d le=%d strict=%d\n", st3dd, st3dle, st3dlT);
        CHECK(st3dd > 0 && st3dle && st3dlT, "ST3d OCC scales the PBR ambient FLOOR only (every channel <= twin, at least one strictly darker)");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "ST3d PBR off rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "ST3d strength default rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "ST3d material defaults rc");
    }
    // ST4. ALPHA-VARIANT INHERITANCE (the R135 binding-6 inheritance precedent
    // extended): the transparent pipeline variant wraps the SHARED main layout,
    // so bindings 7/8/9 ride along automatically - fs_mesh_alpha consumes the
    // OCC texture over the inherited entries. EXACT src-over oracle (the MB2
    // parity-safe class): the flat (100,100,100) emission canvas (unlit black
    // albedo, depth 0.75) then the translucent overlay (mbq4, depth 0.7 passes
    // the strict-Less test; alpha 0.5 -> ea = 0.5 x 1.0; uniform OCC r=0 at
    // strength 0.5 -> ao = 0.5 -> k = 0.75; the GRAY-tile texel 128 x 0.75 =
    // 96 EXACT-integer source): out = 0.5*96 + 0.5*100 = (98,98,98) EXACT at
    // the gray-tile probes (32,32)/(60,60) - integer s+d with even sum under
    // dyadic coverage (no .5 boundary anywhere). The cleared twin (ao=1 ->
    // k=1 -> src=128 -> out=(114,114,114)) DIFFERS (the alpha stage consumes
    // the inherited binding).
    {
        CHECK(nh3d_clear_slot_texture_3d(3) == 0, "ST4 EMI clear rc (idempotent)");
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "ST4 canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "ST4 canvas emission rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "ST4 canvas unlit rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "ST4 canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "ST4 canvas draw rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "ST4 overlay albedo rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "ST4 overlay emission rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "ST4 overlay unlit off rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "ST4 overlay alpha rc");
        CHECK(nh3d_set_slot_texture_3d(2, st_occ_u, 256, 256) == 0, "ST4 OCC upload rc");
        CHECK(nh3d_set_material_occ_strength_3d(0.5f) == 0, "ST4 strength 0.5 rc");
        static uint8_t stfr4[W * H * 4], stfr4t[W * H * 4];
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "ST4 overlay draw rc");
        CHECK(nh_composite() == 0, "ST4 composite");
        CHECK(nh_copy_pixels(stfr4, (size_t)(W * H * 4)) == 0, "ST4 copy");
        CHECK(UPXC(stfr4, 32, 32, 2) == 98 && UPXC(stfr4, 32, 32, 1) == 98 && UPXC(stfr4, 32, 32, 0) == 98 &&
              UPXC(stfr4, 60, 60, 2) == 98 && UPXC(stfr4, 60, 60, 1) == 98 && UPXC(stfr4, 60, 60, 0) == 98,
              "ST4 alpha-variant OCC src-over EXACT (98,98,98) over the (100,100,100) canvas");
        CHECK(nh3d_clear_slot_texture_3d(2) == 0, "ST4 OCC clear rc");
        // The twin needs a FRESH canvas (the first overlay left its composite
        // in the target - compositing onto THAT would double-blend instead of
        // measuring the cleared-twin oracle).
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "ST4 twin canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "ST4 twin canvas emission rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "ST4 twin canvas unlit rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "ST4 twin canvas alpha rc");
        CHECK(MB_DRAW(maquad, malA, 0.5f, 1) == 0, "ST4 twin canvas draw rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "ST4 twin overlay albedo rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "ST4 twin overlay emission rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "ST4 twin overlay unlit off rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "ST4 twin overlay alpha rc");
        CHECK(MB_DRAW(mbq4, malA, 0.5f, 0) == 0, "ST4 twin overlay draw rc");
        CHECK(nh_composite() == 0, "ST4 twin composite");
        CHECK(nh_copy_pixels(stfr4t, (size_t)(W * H * 4)) == 0, "ST4 twin copy");
        CHECK(UPXC(stfr4t, 32, 32, 2) == 114 && UPXC(stfr4t, 32, 32, 1) == 114 && UPXC(stfr4t, 32, 32, 0) == 114,
              "ST4 cleared-twin (114,114,114) EXACT (ao=1 -> k=1 -> src=128)");
        int st4d = 0;
        for (size_t k = 0; k < sizeof(stfr4); k++) { if (stfr4[k] != stfr4t[k]) st4d++; }
        printf("[hdcheck] ST4 alpha-OCC consumption framediff=%d\n", st4d);
        CHECK(st4d > 0, "ST4 the alpha variant CONSUMES the inherited OCC binding");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "ST4 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "ST4 strength default rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "ST4 material defaults rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "ST4 emission zero rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "ST4 unlit off rc");
    }
    // ST5. SETTER LIFECYCLE + RESIZE INTERACTION: (a) swap/clear/re-set -
    // the bound frame differs from the cleared frame AND the re-set frame
    // restores BYTE-IDENTICALLY (the rollback-safe rebuild lifecycle; the
    // P0 probe's F5 pattern at harness level). (b) RESIZE with slots bound:
    // the resolution change rebuilds every capturing bind group through the
    // standing helpers, which recapture the CURRENT slot views LIVE (slot
    // views are resolution-STABLE - NO new capture sites join the rebuild
    // list); after the all-lit reset the redraw is BYTE-IDENTICAL to the
    // pre-resize frame (a stale/dropped slot entry would abort the submit or
    // misrender). (c) The PBR group's rebuild carries the slot views too
    // (structural: the post-resize PBR draw validates + renders).
    {
        static uint8_t stfr5a[W * H * 4], stfr5b[W * H * 4], stfr5c[W * H * 4];
        CHECK(nh3d_set_slot_texture_3d(2, st_occ1, 256, 256) == 0, "ST5a OCC upload rc");
        CHECK(nh3d_set_material_occ_strength_3d(0.5f) == 0, "ST5a strength 0.5 rc");
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST5a bound draw rc");
        CHECK(nh_composite() == 0, "ST5a bound composite");
        CHECK(nh_copy_pixels(stfr5a, (size_t)(W * H * 4)) == 0, "ST5a bound copy");
        CHECK(nh3d_clear_slot_texture_3d(2) == 0, "ST5a clear rc");
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST5a cleared draw rc");
        CHECK(nh_composite() == 0, "ST5a cleared composite");
        CHECK(nh_copy_pixels(stfr5b, (size_t)(W * H * 4)) == 0, "ST5a cleared copy");
        int st5ad = 0;
        for (size_t k = 0; k < sizeof(stfr5a); k++) { if (stfr5a[k] != stfr5b[k]) st5ad++; }
        CHECK(st5ad > 0, "ST5a the bound frame differs from the cleared frame");
        CHECK(nh3d_set_slot_texture_3d(2, st_occ1, 256, 256) == 0, "ST5a re-set rc");
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST5a re-set draw rc");
        CHECK(nh_composite() == 0, "ST5a re-set composite");
        CHECK(nh_copy_pixels(stfr5c, (size_t)(W * H * 4)) == 0, "ST5a re-set copy");
        int st5ab = 0;
        for (size_t k = 0; k < sizeof(stfr5a); k++) { if (stfr5a[k] != stfr5c[k]) st5ab++; }
        printf("[hdcheck] ST5a swap framediff=%d swap-back framediff=%d\n", st5ad, st5ab);
        CHECK(st5ab == 0, "ST5a swap-back to the same texture restores BYTE-IDENTICALLY");
        // (b) resize with the slot bound: frame W (pre-resize, OCC bound +
        // all-lit) vs frame V (post-resize + all-lit reset) - identical.
        static uint8_t stfr5w[W * H * 4], stfr5v[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST5b pre-resize draw rc");
        CHECK(nh_composite() == 0, "ST5b pre-resize composite");
        CHECK(nh_copy_pixels(stfr5w, (size_t)(W * H * 4)) == 0, "ST5b pre-resize copy");
        CHECK(nh3d_shadow_set_resolution_3d(384) == 0, "ST5b resize 384 rc");
        CHECK(nh3d_shadow_set_light_3d(madeflight) == 0, "ST5b all-lit reset rc");
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST5b post-resize draw rc");
        CHECK(nh_composite() == 0, "ST5b post-resize composite");
        CHECK(nh_copy_pixels(stfr5v, (size_t)(W * H * 4)) == 0, "ST5b post-resize copy");
        int st5bb = 0;
        for (size_t k = 0; k < sizeof(stfr5w); k++) { if (stfr5w[k] != stfr5v[k]) st5bb++; }
        printf("[hdcheck] ST5b resize neutrality framediff=%d\n", st5bb);
        CHECK(st5bb == 0, "ST5b the resize rebuild recaptured the slot view LIVE (frame byte-identical)");
        CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "ST5b restore 512 rc");
        CHECK(nh3d_shadow_set_light_3d(madeflight) == 0, "ST5b restore all-lit rc");
        // (c) the PBR group's rebuild carries the slot views (structural).
        CHECK(nh3d_set_slot_texture_3d(0, st_mr, 256, 256) == 0, "ST5c MR upload rc");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "ST5c PBR on rc");
        CHECK(nh3d_draw_mesh_list_3d(qwv, 4, qwi, 6, qvo, qwvn, qio, qwin, 1, qvp, malA, 0.25f, 1) == 0, "ST5c post-resize PBR draw rc");
        CHECK(nh_composite() == 0, "ST5c PBR composite");
        CHECK(nh3d_error_gen() == stgen0, "ST5c the whole ST run fired ZERO Path-A errors so far");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "ST5c PBR off rc");
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "ST5c MR clear rc");
    }
    // ST6. INVALID-INPUT REFUSAL + behavioral no-mutation, with the PART-12
    // NRM LIFT: the kind-1 refusal that pinned the tangent deferral LIFTS now
    // that the GPU tangent plumbing landed (JUSTIFIED PIN FLIP - the R137
    // two-pin-flip precedent): the NRM set/clear pair ACCEPTS (rc 0) and the
    // no-mutation proof extends over the bind+clear CYCLE (the NRM binding is
    // frame-inert in this non-consuming state - stride-32 draws never see the
    // binding). Unknown/negative kinds still refuse, NULL pixels refuse, zero/
    // negative dimensions refuse (the wrapper's int-domain guard), NaN/inf
    // strength refuses, and the CORE entries refuse a NULL host - every
    // refusal leaves the state byte-identical (the post-refusal redraw equals
    // the pre-refusal frame).
    {
        static uint8_t stpx[16];
        memset(stpx, 0x80, sizeof(stpx));
        static uint8_t stfr6a[W * H * 4], stfr6b[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST6 pre-draw rc");
        CHECK(nh_composite() == 0, "ST6 pre composite");
        CHECK(nh_copy_pixels(stfr6a, (size_t)(W * H * 4)) == 0, "ST6 pre copy");
        CHECK(nh3d_set_slot_texture_3d(1, stpx, 4, 4) == 0, "ST6 NRM kind ACCEPTED (part 12 lift)");
        CHECK(nh3d_set_slot_texture_3d(4, stpx, 4, 4) == 1, "ST6 unknown kind 4 REFUSED");
        CHECK(nh3d_set_slot_texture_3d(-1, stpx, 4, 4) == 1, "ST6 negative kind REFUSED");
        CHECK(nh3d_set_slot_texture_3d(0, NULL, 4, 4) == 1, "ST6 NULL pixels REFUSED");
        CHECK(nh3d_set_slot_texture_3d(2, stpx, 0, 4) == 1, "ST6 zero width REFUSED");
        CHECK(nh3d_set_slot_texture_3d(2, stpx, 4, -1) == 1, "ST6 negative height REFUSED");
        CHECK(nh3d_clear_slot_texture_3d(1) == 0, "ST6 NRM clear ACCEPTED (part 12 lift)");
        CHECK(nh3d_clear_slot_texture_3d(5) == 1, "ST6 unknown clear kind REFUSED");
        float snan = 0.0f / 0.0f;
        float s_inf = 1.0f / 0.0f;
        CHECK(nh3d_set_material_occ_strength_3d(snan) == 1, "ST6 NaN strength REFUSED");
        CHECK(nh3d_set_material_occ_strength_3d(s_inf) == 1, "ST6 inf strength REFUSED");
        CHECK(nh3d_set_slot_texture(NULL, 0, stpx, 4, 4) == 1, "ST6 NULL host core REFUSED");
        CHECK(nh3d_clear_slot_texture(NULL, 0) == 1, "ST6 NULL host core clear REFUSED");
        CHECK(nh3d_set_material_occ_strength(NULL, 1.0f) == 1, "ST6 NULL host core strength REFUSED");
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST6 post-draw rc");
        CHECK(nh_composite() == 0, "ST6 post composite");
        CHECK(nh_copy_pixels(stfr6b, (size_t)(W * H * 4)) == 0, "ST6 post copy");
        int st6d = 0;
        for (size_t k = 0; k < sizeof(stfr6a); k++) { if (stfr6a[k] != stfr6b[k]) st6d++; }
        printf("[hdcheck] ST6 refusal no-mutation framediff=%d\n", st6d);
        CHECK(st6d == 0, "ST6 refusals left the render byte-identical (no mutation)");
    }
    // ST7. DETERMINISM + terminal hygiene: twin renders byte-identical; the
    // counter STILL at the ST0 baseline (the whole section - including the
    // resize - fired ZERO Path-A errors); every slot kind cleared + the
    // default material state restored.
    {
        static uint8_t stfr7a[W * H * 4], stfr7b[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST7 twin 1 rc");
        CHECK(nh_composite() == 0, "ST7 twin 1 composite");
        CHECK(nh_copy_pixels(stfr7a, (size_t)(W * H * 4)) == 0, "ST7 twin 1 copy");
        CHECK(MA_DRAW(malA, 0.5f) == 0, "ST7 twin 2 rc");
        CHECK(nh_composite() == 0, "ST7 twin 2 composite");
        CHECK(nh_copy_pixels(stfr7b, (size_t)(W * H * 4)) == 0, "ST7 twin 2 copy");
        int st7d = 0;
        for (size_t k = 0; k < sizeof(stfr7a); k++) { if (stfr7a[k] != stfr7b[k]) st7d++; }
        printf("[hdcheck] ST7 determinism framediff=%d\n", st7d);
        CHECK(st7d == 0, "ST7 twin renders byte-identical (determinism)");
    }
    CHECK(nh3d_error_gen() == stgen0, "ST7 error counter STILL at the ST0 baseline");
    CHECK(nh3d_clear_slot_texture_3d(0) == 0, "ST7 clear MR rc");
    CHECK(nh3d_clear_slot_texture_3d(2) == 0, "ST7 clear OCC rc");
    CHECK(nh3d_clear_slot_texture_3d(3) == 0, "ST7 clear EMI rc");
    CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "ST7 restore strength rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "ST7 restore material rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "ST7 restore emission rc");
    CHECK(nh3d_set_material_unlit_3d(0) == 0, "ST7 restore unlit rc");
    CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "ST7 restore alpha rc");

    // TG. Arc C part 12: GPU TANGENT lane - plumbing inertness + NRM
    // consumption witnesses. Runs LAST (R101-R137 neutrality convention).
    // SCENE: the on-axis quad (center origin, z=0, half-size 1.5, +Z normals,
    // CCW winding) with camera E=(0,0,7) and vp = P*V (the Q-section shape -
    // the camera-position extraction has the closed form C=(0,0,7)); light
    // malA = (0,0,1) (lam = 1.0 EXACT on +Z normals); ambient 0 (bare kernel
    // - the demo leg's measured saturation lesson: any ambient floor clamps
    // the B channel under L1 and MASKS the tilt). The stride-48 stream carries
    // T = (1,0,0), w = +1 on every vertex (the quad's U axis; dyadic-exact);
    // uv (0.5,0.5) everywhere (solid textures sample identically anywhere).
    // SHADOW PREMISE (the MA0/MB0/ST precedent): the map is ALL-LIT - it was
    // recreated (cleared 1.0 at creation) by the last resize and never rendered
    // since -> sh = 1.0 at every pixel. The kernel oracle is the harness's own
    // pbr_oracle (the Q-section port of pbr_shade) fed with the tg_tbn-
    // perturbed normal; +-1 UNORM tolerance (the Q-section convention). The
    // demo GPU leg (scripts/gltf-demo-check.sh) carries the matching Blood-side
    // oracle battery (gdn_oracle_px) - the two lanes' witnesses cross-validate.
    // PIXEL-BUFFER CONTRACT (the TG black-frame bisect's root cause, pinned
    // here so it cannot recur): every synthetic slot buffer MUST span w*h*4
    // bytes - the uploader's row loop reads exactly that many; an undersized
    // buffer reads past the end (the first run's rows 1-3 were OOB zeros and
    // the uv-(0.5,0.5) probe sampled a zero row).
    {
        int tggen0 = nh3d_error_gen();
        // ---- scene streams (stride-48 + the stride-32 split twin) ----
        static float tgv[4 * 12];
        static float tg32[4 * 8];
        static uint16_t tgi[6];
        {
            static const float xs[4] = { -1.5f, 1.5f, 1.5f, -1.5f };
            static const float ys[4] = { -1.5f, -1.5f, 1.5f, 1.5f };
            for (int k = 0; k < 4; k++) {
                float *p = tgv + k * 12;
                p[0] = xs[k]; p[1] = ys[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = 0.5f; p[7] = 0.5f;
                p[8] = 1.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 1.0f;
            }
            tgi[0] = 0; tgi[1] = 1; tgi[2] = 2; tgi[3] = 0; tgi[4] = 2; tgi[5] = 3;
        }
        for (int k = 0; k < 4; k++) memcpy(tg32 + k * 8, tgv + k * 12, 32u);
        // ---- vp (the Q-section on-axis shape) ----
        static float tgP[16], tgV[16], tgvp[16];
        perspective(tgP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(tgV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(tgvp, tgP, tgV);
        const uint64_t tgvo[1] = { 0 }, tgvn[1] = { 4 }, tgio[1] = { 0 }, tgin[1] = { 6 };
        // ---- clean chain + material defaults + PBR ON ----
        const float tgdefL[3] = { 0.25f, 0.25f, 1.0f };
        CHECK(nh3d_shadow_set_light_3d(tgdefL) == 0, "TG0 light rc");
        CHECK(nh3d_shadow_set_pcf_3d(0, 1.0f) == 0, "TG0 pcf off rc");
        CHECK(nh3d_shadow_set_cascade_3d(0, 0.75f) == 0, "TG0 cascade off rc");
        CHECK(nh3d_use_user_shader_3d(0) == 0, "TG0 user off rc");
        CHECK(nh3d_use_mrt_3d(0) == 0, "TG0 mrt off rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "TG0 material rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "TG0 emission rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "TG0 unlit rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "TG0 alpha rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "TG0 occ strength rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "TG0 nrm scale rc");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "TG0 pbr on rc");
        #define TG_TAN_DRAW(light3, amb, clear) \
            nh_draw_mesh_tan_3d(tgv, 4, tgi, 6, tgvp, light3, amb, clear)
        #define TG_PLAIN_DRAW(light3, amb, clear) \
            nh3d_draw_mesh_list_3d(tg32, 4, tgi, 6, tgvo, tgvn, tgio, tgin, 1, \
                                   tgvp, light3, amb, clear)
        // TG1. PLUMBING-INERTNESS (the pin): the tangent-bearing mesh through
        // the tan entry (NO NRM bound - the white-default sentinel routes the
        // draw through the split path) renders IDENTICALLY to its tangent-less
        // twin through the plain entry (both take the PBR variant - the split
        // path delegates to the standard chain verbatim). framediff == 0.
        static uint8_t tgfr1a[W * H * 4], tgfr1b[W * H * 4];
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG1 tan draw rc");
        CHECK(nh_composite() == 0, "TG1 composite");
        CHECK(nh_copy_pixels(tgfr1a, (size_t)(W * H * 4)) == 0, "TG1 copy");
        CHECK(TG_PLAIN_DRAW(malA, 0.0f, 1) == 0, "TG1 twin draw rc");
        CHECK(nh_composite() == 0, "TG1 twin composite");
        CHECK(nh_copy_pixels(tgfr1b, (size_t)(W * H * 4)) == 0, "TG1 twin copy");
        int tg1d = 0;
        for (size_t k = 0; k < sizeof(tgfr1a); k++) { if (tgfr1a[k] != tgfr1b[k]) tg1d++; }
        printf("[hdcheck] TG1 inertness framediff=%d\n", tg1d);
        CHECK(tg1d == 0, "TG1 tangent render identical to twin (plumbing inert)");
        // TG2. INVALID-INPUT REFUSALS (fail closed; frame untouched): NULL
        // pointers / zero counts / capacity overflow -> rc 1, and the post-
        // refusal redraw equals the pre-refusal frame byte-identically.
        static uint8_t tgfr2a[W * H * 4], tgfr2b[W * H * 4];
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG2 pre-draw rc");
        CHECK(nh_composite() == 0, "TG2 pre composite");
        CHECK(nh_copy_pixels(tgfr2a, (size_t)(W * H * 4)) == 0, "TG2 pre copy");
        CHECK(nh_draw_mesh_tan_3d(NULL, 4, tgi, 6, tgvp, malA, 0.0f, 1) == 1, "TG2 NULL verts REFUSED");
        CHECK(nh_draw_mesh_tan_3d(tgv, 4, NULL, 6, tgvp, malA, 0.0f, 1) == 1, "TG2 NULL idx REFUSED");
        CHECK(nh_draw_mesh_tan_3d(tgv, 4, tgi, 6, NULL, malA, 0.0f, 1) == 1, "TG2 NULL vp REFUSED");
        CHECK(nh_draw_mesh_tan_3d(tgv, 4, tgi, 6, tgvp, NULL, 0.0f, 1) == 1, "TG2 NULL light REFUSED");
        CHECK(nh_draw_mesh_tan_3d(tgv, 0, tgi, 6, tgvp, malA, 0.0f, 1) == 1, "TG2 nv=0 REFUSED");
        CHECK(nh_draw_mesh_tan_3d(tgv, 4, tgi, 0, tgvp, malA, 0.0f, 1) == 1, "TG2 ni=0 REFUSED");
        CHECK(nh_draw_mesh_tan_3d(tgv, 257, tgi, 6, tgvp, malA, 0.0f, 1) == 1, "TG2 nv overflow REFUSED");
        CHECK(nh_draw_mesh_tan_3d(tgv, 4, tgi, 257, tgvp, malA, 0.0f, 1) == 1, "TG2 ni overflow REFUSED");
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG2 post-draw rc");
        CHECK(nh_composite() == 0, "TG2 post composite");
        CHECK(nh_copy_pixels(tgfr2b, (size_t)(W * H * 4)) == 0, "TG2 post copy");
        int tg2d = 0;
        for (size_t k = 0; k < sizeof(tgfr2a); k++) { if (tgfr2a[k] != tgfr2b[k]) tg2d++; }
        printf("[hdcheck] TG2 refusal no-mutation framediff=%d\n", tg2d);
        CHECK(tg2d == 0, "TG2 refusals left the render byte-identical (no mutation)");
        // TG3. FLAT-BLUE NEAR-IDENTITY + DUAL ORACLE (the R137 CPU-arm anchor):
        // bind the flat-blue NRM (128,128,255 - synthetic pixels; the rebind
        // proves the lifted kind-1 setter path), draw through the tan entry
        // (fs_mesh_pbr_tbn) and through the plain entry (fs_mesh_pbr geometric
        // - the reference frame). The tbn frame matches the tg_tbn+pbr_oracle
        // expectation within +-1 AND the geometric frame matches its own
        // oracle AND the two frames stay inside the near-identity band (the
        // flat-blue t.xy ~ 0.004 tilts n' by ~0.2 deg; at roughness 1 the D
        // term is normal-INDEPENDENT, so the divergence concentrates in G/F's
        // cosine terms - measured, then pinned).
        static uint8_t tgpx_flat[64];
        for (int k = 0; k < 16; k++) { tgpx_flat[k*4] = 128; tgpx_flat[k*4+1] = 128; tgpx_flat[k*4+2] = 255; tgpx_flat[k*4+3] = 255; }
        CHECK(nh3d_set_slot_texture_3d(1, tgpx_flat, 4, 4) == 0, "TG3 NRM bind rc");
        static uint8_t tgfr3a[W * H * 4], tgfr3b[W * H * 4];
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG3 tbn draw rc");
        CHECK(nh_composite() == 0, "TG3 composite");
        CHECK(nh_copy_pixels(tgfr3a, (size_t)(W * H * 4)) == 0, "TG3 copy");
        CHECK(TG_PLAIN_DRAW(malA, 0.0f, 1) == 0, "TG3 geo draw rc");
        CHECK(nh_composite() == 0, "TG3 geo composite");
        CHECK(nh_copy_pixels(tgfr3b, (size_t)(W * H * 4)) == 0, "TG3 geo copy");
        // The center-pixel probe (32,32) - inside the quad.
        int tgp_i = (32 * W + 32) * 4;
        uint8_t tg_r3a = tgfr3a[tgp_i + 2], tg_g3a = tgfr3a[tgp_i + 1], tg_b3a = tgfr3a[tgp_i];
        uint8_t tg_r3b = tgfr3b[tgp_i + 2], tg_g3b = tgfr3b[tgp_i + 1], tg_b3b = tgfr3b[tgp_i];
        // Oracle A: the flat-blue perturbed frame. Oracle B: the geometric frame.
        float tgnx, tgny, tgnz, tgo3[3];
        tg_tbn(128.0f / 255.0f, 128.0f / 255.0f, 255.0f / 255.0f, 1.0f, 1.0f, &tgnx, &tgny, &tgnz);
        pbr_oracle(1.0f, 1.0f, 1.0f, tgnx, tgny, tgnz, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, tgo3);
        uint8_t tger = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[0] * 255.0f + 0.5f));
        uint8_t tgeg = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[1] * 255.0f + 0.5f));
        uint8_t tgeb = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[2] * 255.0f + 0.5f));
        int tgoa_d = abs((int)tg_r3a - (int)tger) <= 1 && abs((int)tg_g3a - (int)tgeg) <= 1 && abs((int)tg_b3a - (int)tgeb) <= 1;
        pbr_oracle(1.0f, 1.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, tgo3);
        uint8_t tgerb = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[0] * 255.0f + 0.5f));
        uint8_t tgegb = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[1] * 255.0f + 0.5f));
        uint8_t tgebb = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[2] * 255.0f + 0.5f));
        int tgob_d = abs((int)tg_r3b - (int)tgerb) <= 1 && abs((int)tg_g3b - (int)tgegb) <= 1 && abs((int)tg_b3b - (int)tgebb) <= 1;
        int tg3d = 0;
        for (size_t k = 0; k < sizeof(tgfr3a); k++) { if (tgfr3a[k] != tgfr3b[k]) tg3d++; }
        printf("[hdcheck] TG3 flat-blue oracle=%d geo-oracle=%d near-identity framediff=%d px=(%d,%d,%d) orc=(%d,%d,%d)\n",
               tgoa_d, tgob_d, tg3d, tg_r3a, tg_g3a, tg_b3a, tger, tgeg, tgeb);
        CHECK(tgoa_d, "TG3 flat-blue frame matches the TBN+pbr oracle (+-1)");
        CHECK(tgob_d, "TG3 geometric frame matches its oracle (+-1)");
        CHECK(tg3d <= 8, "TG3 flat-blue near-identity band (measured, then pinned)");
        // TG4. RED-DOMINANT TILT + ORACLE + CONSUMPTION: rebind (255,128,255):
        // t = (1, 0.004, 1) -> n' tilts ~45 deg toward the tangent. The frame
        // matches its oracle AND DIFFERS from the geometric reference beyond
        // the near-identity band (the tilt is CONSUMED - at ambient 0 the B
        // channel reads ~181 vs the geometric 255, the demo leg's measured
        // saturation lesson inverted into a discriminator).
        static uint8_t tgpx_red[64];
        for (int k = 0; k < 16; k++) { tgpx_red[k*4] = 255; tgpx_red[k*4+1] = 128; tgpx_red[k*4+2] = 255; tgpx_red[k*4+3] = 255; }
        CHECK(nh3d_set_slot_texture_3d(1, tgpx_red, 4, 4) == 0, "TG4 NRM rebind rc");
        static uint8_t tgfr4[W * H * 4];
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG4 tilt draw rc");
        CHECK(nh_composite() == 0, "TG4 composite");
        CHECK(nh_copy_pixels(tgfr4, (size_t)(W * H * 4)) == 0, "TG4 copy");
        uint8_t tg_r4 = tgfr4[tgp_i + 2], tg_g4 = tgfr4[tgp_i + 1], tg_b4 = tgfr4[tgp_i];
        tg_tbn(255.0f / 255.0f, 128.0f / 255.0f, 255.0f / 255.0f, 1.0f, 1.0f, &tgnx, &tgny, &tgnz);
        pbr_oracle(1.0f, 1.0f, 1.0f, tgnx, tgny, tgnz, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, tgo3);
        uint8_t tger4 = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[0] * 255.0f + 0.5f));
        uint8_t tgeg4 = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[1] * 255.0f + 0.5f));
        uint8_t tgeb4 = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[2] * 255.0f + 0.5f));
        int tgo4_d = abs((int)tg_r4 - (int)tger4) <= 1 && abs((int)tg_g4 - (int)tgeg4) <= 1 && abs((int)tg_b4 - (int)tgeb4) <= 1;
        int tg4d = 0;
        for (size_t k = 0; k < sizeof(tgfr3b); k++) { if (tgfr3b[k] != tgfr4[k]) tg4d++; }
        printf("[hdcheck] TG4 tilt oracle=%d consumed framediff=%d px=(%d,%d,%d) orc=(%d,%d,%d)\n",
               tgo4_d, tg4d, tg_r4, tg_g4, tg_b4, tger4, tgeg4, tgeb4);
        CHECK(tgo4_d, "TG4 red-tilt frame matches the TBN+pbr oracle (+-1)");
        CHECK(tg4d > 8, "TG4 red tilt CONSUMED (differs beyond the near-identity band)");
        // TG5. HANDEDNESS MIRROR (the sign fold is load-bearing): green-
        // dominant (128,255,255) under malB = (0.6,0.8,0) - OFF-AXIS, because
        // with malA the kernel would be blind to the bitangent's y-sign (every
        // dot rides the z axis). The w=+1 frame lights; the w=-1 twin (a
        // stride-48 stream copy with the w lane flipped - the C-side gate still
        // passes, every vertex carries a frame) folds B' the other way and
        // lands in shadow (nol < 0 -> the facing guard). Each frame matches its
        // oracle AND the two frames DIFFER.
        static uint8_t tgpx_green[64];
        for (int k = 0; k < 16; k++) { tgpx_green[k*4] = 128; tgpx_green[k*4+1] = 255; tgpx_green[k*4+2] = 255; tgpx_green[k*4+3] = 255; }
        CHECK(nh3d_set_slot_texture_3d(1, tgpx_green, 4, 4) == 0, "TG5 NRM rebind rc");
        static float tgv_m[4 * 12];
        memcpy(tgv_m, tgv, sizeof(tgv));
        for (int k = 0; k < 4; k++) tgv_m[k * 12 + 11] = -1.0f;
        static uint8_t tgfr5a[W * H * 4], tgfr5b[W * H * 4];
        CHECK(nh_draw_mesh_tan_3d(tgv, 4, tgi, 6, tgvp, malB, 0.0f, 1) == 0, "TG5 w+1 draw rc");
        CHECK(nh_composite() == 0, "TG5 w+1 composite");
        CHECK(nh_copy_pixels(tgfr5a, (size_t)(W * H * 4)) == 0, "TG5 w+1 copy");
        CHECK(nh_draw_mesh_tan_3d(tgv_m, 4, tgi, 6, tgvp, malB, 0.0f, 1) == 0, "TG5 w-1 draw rc");
        CHECK(nh_composite() == 0, "TG5 w-1 composite");
        CHECK(nh_copy_pixels(tgfr5b, (size_t)(W * H * 4)) == 0, "TG5 w-1 copy");
        uint8_t tg_r5a = tgfr5a[tgp_i + 2], tg_g5a = tgfr5a[tgp_i + 1], tg_b5a = tgfr5a[tgp_i];
        uint8_t tg_r5b = tgfr5b[tgp_i + 2], tg_g5b = tgfr5b[tgp_i + 1], tg_b5b = tgfr5b[tgp_i];
        tg_tbn(128.0f / 255.0f, 255.0f / 255.0f, 255.0f / 255.0f, 1.0f, 1.0f, &tgnx, &tgny, &tgnz);
        pbr_oracle(1.0f, 1.0f, 1.0f, tgnx, tgny, tgnz, 0.0f, 0.0f, 1.0f, 0.6f, 0.8f, 0.0f, 0.6f, 0.8f, 0.0f, 0.0f, 1.0f, tgo3);
        uint8_t tger5a = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[0] * 255.0f + 0.5f));
        uint8_t tgeg5a = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[1] * 255.0f + 0.5f));
        uint8_t tgeb5a = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[2] * 255.0f + 0.5f));
        tg_tbn(128.0f / 255.0f, 255.0f / 255.0f, 255.0f / 255.0f, -1.0f, 1.0f, &tgnx, &tgny, &tgnz);
        pbr_oracle(1.0f, 1.0f, 1.0f, tgnx, tgny, tgnz, 0.0f, 0.0f, 1.0f, 0.6f, 0.8f, 0.0f, 0.6f, 0.8f, 0.0f, 0.0f, 1.0f, tgo3);
        uint8_t tger5b = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[0] * 255.0f + 0.5f));
        uint8_t tgeg5b = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[1] * 255.0f + 0.5f));
        uint8_t tgeb5b = (uint8_t)fminf(255.0f, fmaxf(0.0f, tgo3[2] * 255.0f + 0.5f));
        int tgo5a_d = abs((int)tg_r5a - (int)tger5a) <= 1 && abs((int)tg_g5a - (int)tgeg5a) <= 1 && abs((int)tg_b5a - (int)tgeb5a) <= 1;
        int tgo5b_d = abs((int)tg_r5b - (int)tger5b) <= 1 && abs((int)tg_g5b - (int)tgeg5b) <= 1 && abs((int)tg_b5b - (int)tgeb5b) <= 1;
        int tg5d = 0;
        for (size_t k = 0; k < sizeof(tgfr5a); k++) { if (tgfr5a[k] != tgfr5b[k]) tg5d++; }
        printf("[hdcheck] TG5 mirror oracle=%d/%d differs framediff=%d wp1=(%d,%d,%d) wm1=(%d,%d,%d)\n",
               tgo5a_d, tgo5b_d, tg5d, tg_r5a, tg_g5a, tg_b5a, tg_r5b, tg_g5b, tg_b5b);
        CHECK(tgo5a_d, "TG5 w=+1 frame matches its oracle (+-1)");
        CHECK(tgo5b_d, "TG5 w=-1 frame matches its oracle (+-1)");
        CHECK(tg5d > 0, "TG5 handedness mirror DISCRIMINATES (sign fold load-bearing)");
        // TG6. NRM-ABSENT byte-identity: clear kind 1 -> the tan draw routes
        // through the split path -> the PBR variant's geometric stage == the
        // reference frame's pipeline + uniforms EXACTLY (framediff 0 -
        // structural: same pipeline, same uploads, same stride-32 bytes).
        CHECK(nh3d_clear_slot_texture_3d(1) == 0, "TG6 NRM clear rc");
        static uint8_t tgfr6[W * H * 4];
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG6 absent draw rc");
        CHECK(nh_composite() == 0, "TG6 composite");
        CHECK(nh_copy_pixels(tgfr6, (size_t)(W * H * 4)) == 0, "TG6 copy");
        int tg6d = 0;
        for (size_t k = 0; k < sizeof(tgfr3b); k++) { if (tgfr3b[k] != tgfr6[k]) tg6d++; }
        printf("[hdcheck] TG6 absent framediff=%d\n", tg6d);
        CHECK(tg6d == 0, "TG6 cleared NRM renders byte-identically to the geometric frame");
        // TG7. GATE FALLBACK (partial-tangent frame): zero vertex 2's tan_w on
        // a stream copy -> the C-side per-draw gate fails -> the split path
        // renders the geometric normal verbatim (the CPU arm's fallback
        // semantics at mesh granularity) == the reference frame (framediff 0).
        static float tgv_p[4 * 12];
        memcpy(tgv_p, tgv, sizeof(tgv));
        tgv_p[2 * 12 + 11] = 0.0f;
        CHECK(nh3d_set_slot_texture_3d(1, tgpx_green, 4, 4) == 0, "TG7 NRM rebind rc");
        static uint8_t tgfr7[W * H * 4];
        CHECK(nh_draw_mesh_tan_3d(tgv_p, 4, tgi, 6, tgvp, malA, 0.0f, 1) == 0, "TG7 gate draw rc");
        CHECK(nh_composite() == 0, "TG7 composite");
        CHECK(nh_copy_pixels(tgfr7, (size_t)(W * H * 4)) == 0, "TG7 copy");
        int tg7d = 0;
        for (size_t k = 0; k < sizeof(tgfr3b); k++) { if (tgfr3b[k] != tgfr7[k]) tg7d++; }
        printf("[hdcheck] TG7 gate-fallback framediff=%d\n", tg7d);
        CHECK(tg7d == 0, "TG7 partial-tangent frame falls back to the geometric normal");
        // TG8. NRM SCALE: NaN/inf refuse (rc 1, no mutation); 2.0 changes the
        // frame vs 1.0 (pad2 CONSUMED); restore 1.0.
        float tgs_nan = 0.0f / 0.0f;
        float tgs_inf = 1.0f / 0.0f;
        CHECK(nh3d_set_material_nrm_scale_3d(tgs_nan) == 1, "TG8 NaN scale REFUSED");
        CHECK(nh3d_set_material_nrm_scale_3d(tgs_inf) == 1, "TG8 inf scale REFUSED");
        CHECK(nh3d_set_material_nrm_scale(NULL, 1.0f) == 1, "TG8 NULL host core REFUSED");
        CHECK(nh3d_set_material_nrm_scale_3d(2.0f) == 0, "TG8 scale 2.0 rc");
        static uint8_t tgfr8[W * H * 4];
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG8 scale draw rc");
        CHECK(nh_composite() == 0, "TG8 composite");
        CHECK(nh_copy_pixels(tgfr8, (size_t)(W * H * 4)) == 0, "TG8 copy");
        int tg8d = 0;
        for (size_t k = 0; k < sizeof(tgfr4); k++) { if (tgfr4[k] != tgfr8[k]) tg8d++; }
        printf("[hdcheck] TG8 scale-consumed framediff=%d\n", tg8d);
        CHECK(tg8d > 0, "TG8 nrm_scale CONSUMED (pad2 changes the frame)");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "TG8 scale restore rc");
        // TG9. DETERMINISM: the flat-blue consumption frame re-rendered
        // byte-identical (the twin protocol; also == the TG3 frame - no state
        // drift across the section).
        CHECK(nh3d_set_slot_texture_3d(1, tgpx_flat, 4, 4) == 0, "TG9 NRM rebind rc");
        static uint8_t tgfr9a[W * H * 4], tgfr9b[W * H * 4];
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG9 twin 1 rc");
        CHECK(nh_composite() == 0, "TG9 twin 1 composite");
        CHECK(nh_copy_pixels(tgfr9a, (size_t)(W * H * 4)) == 0, "TG9 twin 1 copy");
        CHECK(TG_TAN_DRAW(malA, 0.0f, 1) == 0, "TG9 twin 2 rc");
        CHECK(nh_composite() == 0, "TG9 twin 2 composite");
        CHECK(nh_copy_pixels(tgfr9b, (size_t)(W * H * 4)) == 0, "TG9 twin 2 copy");
        int tg9d = 0, tg9c = 0;
        for (size_t k = 0; k < sizeof(tgfr9a); k++) { if (tgfr9a[k] != tgfr9b[k]) tg9d++; }
        for (size_t k = 0; k < sizeof(tgfr3a); k++) { if (tgfr3a[k] != tgfr9a[k]) tg9c++; }
        printf("[hdcheck] TG9 determinism framediff=%d vs-tg3 framediff=%d\n", tg9d, tg9c);
        CHECK(tg9d == 0, "TG9 twin renders byte-identical (determinism)");
        CHECK(tg9c == 0, "TG9 frame matches the TG3 flat-blue frame (no state drift)");
        // TG10. terminal hygiene + the error counter STILL at the baseline.
        CHECK(nh3d_error_gen() == tggen0, "TG10 error counter unchanged across the whole section");
        CHECK(nh3d_clear_slot_texture_3d(1) == 0, "TG10 NRM clear rc");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "TG10 PBR off rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "TG10 scale restore rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "TG10 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "TG10 emission restore rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "TG10 unlit restore rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "TG10 alpha restore rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "TG10 occ strength restore rc");
    }

    // SECTION SA (Arc C part 13): GPU-lane SAMPLER APPLICATION - the import
    // arc's top remaining item ("GPU sampler application (host follow-up)":
    // the R136 CPU arm landed the sampler ENUM consumption vocabulary in sw3d
    // and this arc mirrors it GPU-side with per-texture sampler objects built
    // from the stored glTF enums). The mesh lane's layouts carry the slot-
    // SAMPLER bindings (main/PBR 11/12/13; tan-NRM adds 14) and the atlas
    // sampler rides binding 2 through the effective-handle shape (the module
    // override when set, else h->sampler ITSELF - neutrality by construction).
    // WITNESS CARRIER: UNLIT - the early return sits BEFORE the shadow sample
    // AND the ambient term, so out = albedo x atlas_texel + emission_factor x
    // emi_texel EXACTLY (shadow-state-independent: the TG section's shadow
    // renders leave the map non-default; the unlit path never reads it). White
    // albedo + zero emission (SA1-SA3) reduces the output to the raw atlas
    // texel (the MA1 degeneration mirrored); emission (1,1,1) (SA4) adds the
    // EMI slot texel per channel. SCENE: two custom clip-space quads on the
    // standing 256x256 tile atlas (8x8 grid of 32px tiles: tile 0 RED
    // (255,0,0), tile 1 BLUE (0,0,255), the rest GRAY (128,128,128) - the
    // make_atlas layout): the RP quad's UVs span u in [0, 1.5] (screen x ->
    // u_tex = 6x, the WRAP REGION beyond the 256-texel edge) and the MIRROR
    // quad's UVs span u in [-1, 1] (u_tex = 8x - 256, the NEGATIVE region).
    // Probe placement: >= 2 texels inside the target tile's interior at the
    // pixel-center rounding scale (+-3 texels at the RP quad's 6-texels/px,
    // +-4 at the mirror quad's 8) - the bilinear taps never mix tiles and the
    // backend's half-texel LINEAR convention (the P0 conv/nmap finding) cannot
    // move a probe out of its tile. EXACT-ORACLE bytes: the tile colors are
    // pure integers and the unlit composition is addition/clamp only.
    int sagen0 = nh3d_error_gen();
    nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
    CHECK(nh3d_shadow_set_light_3d(madeflight) == 0, "SA0 shadow light reset rc");
    CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "SA0 material defaults rc");
    CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "SA0 emission zero rc");
    CHECK(nh3d_set_material_unlit_3d(1) == 0, "SA0 unlit ON (the witness carrier) rc");
    CHECK(nh3d_set_material_pbr_3d(0) == 0, "SA0 PBR off rc");
    CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "SA0 alpha default rc");
    CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "SA0 occ strength default rc");
    // The two witness quads (stride-32: pos3 nrm3 uv2; the SAME clip-space
    // geometry as maquad - vertices +-1, z = 0.5, identity m, +Z normals).
    static const float sarq[4 * 8] = {
        -1.0f,  1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  0.0f, 0.0f,
         1.0f,  1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  1.5f, 0.0f,
         1.0f, -1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  1.5f, 1.0f,
        -1.0f, -1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  0.0f, 1.0f,
    };
    static const float samq[4 * 8] = {
        -1.0f,  1.0f, 0.5f,  0.0f, 0.0f, 1.0f, -1.0f, 0.0f,
         1.0f,  1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  1.0f, 0.0f,
         1.0f, -1.0f, 0.5f,  0.0f, 0.0f, 1.0f,  1.0f, 1.0f,
        -1.0f, -1.0f, 0.5f,  0.0f, 0.0f, 1.0f, -1.0f, 1.0f,
    };
    static const uint16_t saiidx[6] = { 0, 3, 2, 0, 2, 1 };
    static const uint64_t saov[1] = { 0u };
    static const uint64_t san[1] = { 4u };
    static const uint64_t saoff[1] = { 0u };
    static const uint64_t sanc[1] = { 6u };
    #define SA_DRAW(quad) \
        nh3d_draw_mesh_list_3d((quad), 4, saiidx, 6, saov, san, saoff, sanc, 1, \
                               mavid, malA, 0.5f, 1)
    // SA0b. BASELINE DEGENERATION under the sampler machinery: the default
    // state (no overrides) renders the raw texels EXACTLY through the extended
    // layouts (the harness-level neutrality twin of the demo's sam-neutral).
    static uint8_t safr0[W * H * 4];
    {
        CHECK(MA_DRAW(malA, 0.5f) == 0, "SA0b baseline draw rc");
        CHECK(nh_composite() == 0, "SA0b baseline composite");
        CHECK(nh_copy_pixels(safr0, (size_t)(W * H * 4)) == 0, "SA0b baseline copy");
        CHECK(UPXC(safr0, 4, 4, 2) == 255 && UPXC(safr0, 4, 4, 1) == 0 && UPXC(safr0, 4, 4, 0) == 0 &&
              UPXC(safr0, 12, 4, 2) == 0 && UPXC(safr0, 12, 4, 1) == 0 && UPXC(safr0, 12, 4, 0) == 255 &&
              UPXC(safr0, 20, 4, 2) == 128 && UPXC(safr0, 20, 4, 1) == 128 && UPXC(safr0, 20, 4, 0) == 128,
              "SA0b default-state degeneration: raw texels EXACT under the extended layouts (unlit carrier)");
    }
    // SA1. ATLAS REPEAT WRAP (exact): bridge the REPEAT enums (the glTF values
    // the importer stores verbatim); probe x=4 (u_tex 24 -> tile 0 RED - the
    // in-domain control), x=44 (u_tex 264 -> REPEAT fold 8 -> tile 0 RED) and
    // x=52 (u_tex 312 -> fold 56 -> tile 1 BLUE); the CLAMP control sends x=44
    // to the clamped edge (col 255 -> tile 7 GRAY) - the teeth (a dropped wrap
    // mapping fires). Every expected byte a pure tile integer.
    CHECK(nh3d_set_atlas_sampler_3d(10497, 33071, 9985, 9985) == 0, "SA1 REPEAT bridge rc");
    {
        static uint8_t safr1[W * H * 4];
        CHECK(SA_DRAW(sarq) == 0, "SA1 draw rc");
        CHECK(nh_composite() == 0, "SA1 composite");
        CHECK(nh_copy_pixels(safr1, (size_t)(W * H * 4)) == 0, "SA1 copy");
        CHECK(UPXC(safr1, 4, 4, 2) == 255 && UPXC(safr1, 4, 4, 1) == 0 && UPXC(safr1, 4, 4, 0) == 0 &&
              UPXC(safr1, 44, 4, 2) == 255 && UPXC(safr1, 44, 4, 1) == 0 && UPXC(safr1, 44, 4, 0) == 0 &&
              UPXC(safr1, 52, 4, 2) == 0 && UPXC(safr1, 52, 4, 1) == 0 && UPXC(safr1, 52, 4, 0) == 255,
              "SA1 REPEAT wrap EXACT (in-domain RED / fold-8 RED / fold-56 BLUE)");
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "SA1 CLAMP control rc");
        static uint8_t safr1c[W * H * 4];
        CHECK(SA_DRAW(sarq) == 0, "SA1 clamp-control draw rc");
        CHECK(nh_composite() == 0, "SA1 clamp-control composite");
        CHECK(nh_copy_pixels(safr1c, (size_t)(W * H * 4)) == 0, "SA1 clamp-control copy");
        CHECK(UPXC(safr1c, 44, 4, 2) == 128 && UPXC(safr1c, 44, 4, 1) == 128 && UPXC(safr1c, 44, 4, 0) == 128,
              "SA1 CLAMP control TEETH: the wrap-region probe reads the clamped-edge GRAY (wrap mapping load-bearing)");
        int sa1d = 0;
        for (size_t k = 0; k < sizeof(safr1); k++) { if (safr1[k] != safr1c[k]) sa1d++; }
        printf("[hdcheck] SA1 repeat-vs-clamp framediff=%d\n", sa1d);
        CHECK(sa1d > 0, "SA1 REPEAT frame DIFFERS from the CLAMP control (wrap consumed)");
    }
    // SA2. MIRRORED_REPEAT TRIANGLE-WAVE (exact + swap teeth): the MIRROR
    // quad's symmetric pair x=27 (u_tex -40 -> fold 40 -> tile 1 BLUE) and
    // x=37 (u_tex +40 -> fold 40 -> tile 1 BLUE) - p and -p agree (the
    // triangle wave about 0); the REPEAT swap control breaks the symmetry
    // (x=27 -> 216 -> tile 6 GRAY vs x=37 -> 40 BLUE) - a dropped MirrorRepeat
    // mapping fires.
    CHECK(nh3d_set_atlas_sampler_3d(33648, 33071, 9985, 9985) == 0, "SA2 MIRROR bridge rc");
    {
        static uint8_t safr2[W * H * 4];
        CHECK(SA_DRAW(samq) == 0, "SA2 draw rc");
        CHECK(nh_composite() == 0, "SA2 composite");
        CHECK(nh_copy_pixels(safr2, (size_t)(W * H * 4)) == 0, "SA2 copy");
        CHECK(UPXC(safr2, 27, 4, 2) == 0 && UPXC(safr2, 27, 4, 1) == 0 && UPXC(safr2, 27, 4, 0) == 255 &&
              UPXC(safr2, 37, 4, 2) == 0 && UPXC(safr2, 37, 4, 1) == 0 && UPXC(safr2, 37, 4, 0) == 255,
              "SA2 MIRROR triangle-wave pair EXACT (both folds land tile 1 BLUE)");
        CHECK(nh3d_set_atlas_sampler_3d(10497, 33071, 9985, 9985) == 0, "SA2 swap-control rc");
        static uint8_t safr2s[W * H * 4];
        CHECK(SA_DRAW(samq) == 0, "SA2 swap-control draw rc");
        CHECK(nh_composite() == 0, "SA2 swap-control composite");
        CHECK(nh_copy_pixels(safr2s, (size_t)(W * H * 4)) == 0, "SA2 swap-control copy");
        CHECK(UPXC(safr2s, 27, 4, 2) == 128 && UPXC(safr2s, 27, 4, 1) == 128 && UPXC(safr2s, 27, 4, 0) == 128 &&
              UPXC(safr2s, 37, 4, 2) == 0 && UPXC(safr2s, 37, 4, 1) == 0 && UPXC(safr2s, 37, 4, 0) == 255,
              "SA2 REPEAT swap TEETH: the symmetry breaks (GRAY vs BLUE - MirrorRepeat mapping load-bearing)");
    }
    // SA3. NEAREST-vs-LINEAR DIVERGENCE (the AND-rule's GPU equivalent) -
    // CONVENTION-AGNOSTIC STRIPE DESIGN. The backend's LINEAR blend-position
    // convention measured REGIME-DEPENDENT: the P0 magnification/fixed-coord
    // probe showed a half-texel offset (LINEAR blending as if sampling at
    // (texel_coord - 0.5)), while the engine-lane integer-u_tex minification
    // regime showed NEAREST == LINEAR at integer pixel centers (the first
    // draft of this witness used the 6-texels/px tile quad - every pixel
    // center landed at an integer u_tex and the two filter frames came out
    // IDENTICAL, framediff 0 - the honest negative record that drove the
    // redesign). The stripe witness removes the convention dependence
    // ENTIRELY: a 64x64 texture of 1-texel-wide alternating RED/BLUE columns
    // makes EVERY neighboring texel pair differ, so ANY non-integer effective
    // sample coordinate diverges from NEAREST under EITHER convention; the RP
    // quad's 1.5-texels/px mapping puts every pixel center at a non-integer
    // u_tex (fracs .75/.25 alternating) - divergence is guaranteed under both
    // conventions. The 64-wide upload is STRUCTURALLY aligned (64*4 = 256
    // bytes/row - the errrow class). ORDERING-SAFE: nh_upload_atlas replaces
    // the atlas view WITHOUT a bind-group rebuild (the demo's finding), so the
    // NEAREST bridge setter immediately follows the upload (its rebuild
    // recaptures the NEW atlas view) and every draw below runs post-rebuild.
    // The standing tile atlas is RESTORED at the section's end (make_atlas
    // re-upload + a rebuild-forcing sampler set + a tile-probe sanity draw)
    // so SA4/SA5 keep their tile-color oracles.
    {
        static uint8_t sastrip[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x % 2 == 0) { sastrip[i] = 255; sastrip[i + 1] = 0; sastrip[i + 2] = 0; }
                else            { sastrip[i] = 0;   sastrip[i + 1] = 0; sastrip[i + 2] = 255; }
                sastrip[i + 3] = 255;
            }
        }
        CHECK(nh_upload_atlas(sastrip, 64, 64) == 1, "SA3 stripe upload rc");
        CHECK(nh3d_set_atlas_sampler_3d(10497, 33071, 9728, 9728) == 0, "SA3 NEAREST bridge rc");
        static uint8_t safr3n[W * H * 4], safr3l[W * H * 4];
        CHECK(SA_DRAW(sarq) == 0, "SA3 nearest draw rc");
        CHECK(nh_composite() == 0, "SA3 nearest composite");
        CHECK(nh_copy_pixels(safr3n, (size_t)(W * H * 4)) == 0, "SA3 nearest copy");
        CHECK(nh3d_set_atlas_sampler_3d(10497, 33071, 9985, 9985) == 0, "SA3 LINEAR bridge rc");
        CHECK(SA_DRAW(sarq) == 0, "SA3 linear draw rc");
        CHECK(nh_composite() == 0, "SA3 linear composite");
        CHECK(nh_copy_pixels(safr3l, (size_t)(W * H * 4)) == 0, "SA3 linear copy");
        int sa3d = 0;
        for (size_t k = 0; k < sizeof(safr3n); k++) { if (safr3n[k] != safr3l[k]) sa3d++; }
        printf("[hdcheck] SA3 nearest-vs-linear framediff=%d\n", sa3d);
        CHECK(sa3d > 0, "SA3 filter enums CONSUMED (stripe texture: NEAREST frame differs from LINEAR under either blend convention)");
        // RESTORE the standing tile atlas for SA4/SA5 (re-upload + the
        // rebuild-forcing sampler set + the tile-probe sanity draw). The
        // restore sampler is the REPEAT+LINEAR state SA4's wrap-region probes
        // expect (the state held constant across SA4's two draws).
        static uint8_t saatl[256 * 256 * 4];
        make_atlas(saatl);
        CHECK(nh_upload_atlas(saatl, 256, 256) == 1, "SA3 atlas restore upload rc");
        CHECK(nh3d_set_atlas_sampler_3d(10497, 33071, 9985, 9985) == 0, "SA3 atlas restore sampler rc");
        static uint8_t safr3r[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "SA3 restore draw rc");
        CHECK(nh_composite() == 0, "SA3 restore composite");
        CHECK(nh_copy_pixels(safr3r, (size_t)(W * H * 4)) == 0, "SA3 restore copy");
        CHECK(UPXC(safr3r, 4, 4, 2) == 255 && UPXC(safr3r, 4, 4, 1) == 0 && UPXC(safr3r, 4, 4, 0) == 0 &&
              UPXC(safr3r, 12, 4, 2) == 0 && UPXC(safr3r, 12, 4, 1) == 0 && UPXC(safr3r, 12, 4, 0) == 255 &&
              UPXC(safr3r, 20, 4, 2) == 128 && UPXC(safr3r, 20, 4, 1) == 128 && UPXC(safr3r, 20, 4, 0) == 128,
              "SA3 standing-atlas restore sanity: tile probes RED/BLUE/GRAY EXACT again");
    }
    // SA4. PER-SLOT SAMPLER APPLICATION (the harness-only witness): the EMI
    // slot carries a half-split texture (left half (64,64,64), right half
    // (16,16,16)) and its OWN REPEAT sampler (binding 12 - the slot-sampler
    // path, NOT the atlas sampler); the RP quad's wrap-region probe x=44
    // (u_tex 264) folds to EMI texel 8 (LEFT half -> (64,64,64)) while the
    // CLAMP slot-sampler control holds the 255-edge (RIGHT half ->
    // (16,16,16)). Unlit composition: out = atlas_RED + emi_texel per channel
    // (R saturates 319 -> 255 EXACT): REPEAT -> (255,64,64); CLAMP ->
    // (255,16,16). Exact integers; the slot sampler is load-bearing.
    {
        static uint8_t saemi[256 * 256 * 4];
        for (int y = 0; y < 256; y++) {
            for (int x = 0; x < 256; x++) {
                size_t i = ((size_t)y * 256 + (size_t)x) * 4;
                uint8_t v = (x < 128) ? 64 : 16;
                saemi[i] = v; saemi[i + 1] = v; saemi[i + 2] = v; saemi[i + 3] = 255;
            }
        }
        CHECK(nh3d_set_slot_texture_3d(3, saemi, 256, 256) == 0, "SA4 EMI upload rc");
        CHECK(nh3d_set_material_emission_3d(1.0f, 1.0f, 1.0f) == 0, "SA4 emission white rc");
        CHECK(nh3d_set_slot_sampler_3d(3, 10497, 33071, 9985, 9985) == 0, "SA4 EMI REPEAT slot sampler rc");
        static uint8_t safr4a[W * H * 4];
        CHECK(SA_DRAW(sarq) == 0, "SA4 repeat draw rc");
        CHECK(nh_composite() == 0, "SA4 repeat composite");
        CHECK(nh_copy_pixels(safr4a, (size_t)(W * H * 4)) == 0, "SA4 repeat copy");
        CHECK(UPXC(safr4a, 44, 4, 2) == 255 && UPXC(safr4a, 44, 4, 1) == 64 && UPXC(safr4a, 44, 4, 0) == 64,
              "SA4 EMI slot REPEAT wrap EXACT (fold-8 LEFT half -> (255,64,64), R saturated)");
        CHECK(nh3d_set_slot_sampler_3d(3, 33071, 33071, 9985, 9985) == 0, "SA4 EMI CLAMP control rc");
        static uint8_t safr4b[W * H * 4];
        CHECK(SA_DRAW(sarq) == 0, "SA4 clamp-control draw rc");
        CHECK(nh_composite() == 0, "SA4 clamp-control composite");
        CHECK(nh_copy_pixels(safr4b, (size_t)(W * H * 4)) == 0, "SA4 clamp-control copy");
        CHECK(UPXC(safr4b, 44, 4, 2) == 255 && UPXC(safr4b, 44, 4, 1) == 16 && UPXC(safr4b, 44, 4, 0) == 16,
              "SA4 EMI slot CLAMP control TEETH (255-edge RIGHT half -> (255,16,16) - slot sampler load-bearing)");
        int sa4d = 0;
        for (size_t k = 0; k < sizeof(safr4a); k++) { if (safr4a[k] != safr4b[k]) sa4d++; }
        printf("[hdcheck] SA4 slot-repeat-vs-clamp framediff=%d\n", sa4d);
        CHECK(sa4d > 0, "SA4 slot sampler CONSUMED (REPEAT frame differs from CLAMP control)");
        // The atlas sampler state is HELD CONSTANT across both draws (the
        // SA3 LINEAR bridge) - the discrimination rides the EMI SLOT sampler
        // ALONE (the per-binding independence pinned).
    }
    // SA5. DETERMINISM + refusal battery + unknown-enum fail-safe + the full
    // clear cycle restoring the baseline frame BYTE-IDENTICALLY (the neutrality
    // contract closed end-to-end through the whole lifecycle) + terminal
    // hygiene + the error counter STILL at the baseline.
    {
        CHECK(nh3d_set_slot_sampler_3d(3, 10497, 33071, 9985, 9985) == 0, "SA5 EMI sampler restore rc");
        CHECK(nh3d_set_atlas_sampler_3d(10497, 33071, 9985, 9985) == 0, "SA5 atlas REPEAT rc");
        static uint8_t safr5a[W * H * 4], safr5b[W * H * 4];
        CHECK(SA_DRAW(sarq) == 0, "SA5 twin 1 draw rc");
        CHECK(nh_composite() == 0, "SA5 twin 1 composite");
        CHECK(nh_copy_pixels(safr5a, (size_t)(W * H * 4)) == 0, "SA5 twin 1 copy");
        CHECK(nh3d_set_atlas_sampler_3d(10497, 33071, 9985, 9985) == 0, "SA5 twin 2 re-bridge rc");
        CHECK(SA_DRAW(sarq) == 0, "SA5 twin 2 draw rc");
        CHECK(nh_composite() == 0, "SA5 twin 2 composite");
        CHECK(nh_copy_pixels(safr5b, (size_t)(W * H * 4)) == 0, "SA5 twin 2 copy");
        int sa5d = 0;
        for (size_t k = 0; k < sizeof(safr5a); k++) { if (safr5a[k] != safr5b[k]) sa5d++; }
        printf("[hdcheck] SA5 determinism framediff=%d\n", sa5d);
        CHECK(sa5d == 0, "SA5 twin renders byte-identical (determinism under the replace path)");
        // Refusal battery: unknown kinds refuse closed (rc 1, NO mutation).
        CHECK(nh3d_set_slot_sampler_3d(4, 10497, 10497, 9985, 9985) == 1, "SA5 kind 4 REFUSED");
        CHECK(nh3d_set_slot_sampler_3d(-1, 10497, 10497, 9985, 9985) == 1, "SA5 kind -1 REFUSED");
        CHECK(nh3d_clear_slot_sampler_3d(4) == 1, "SA5 clear kind 4 REFUSED");
        CHECK(nh3d_set_atlas_sampler(NULL, 10497, 10497, 9985, 9985) == 1, "SA5 NULL atlas core REFUSED");
        CHECK(nh3d_set_slot_sampler(NULL, 0, 10497, 10497, 9985, 9985) == 1, "SA5 NULL slot core REFUSED");
        // Clean the EMI contribution FIRST (texture + emission) so the
        // unknown-enum draw below witnesses the ATLAS sampler alone.
        CHECK(nh3d_clear_slot_texture_3d(3) == 0, "SA5 EMI texture clear rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "SA5 emission zero rc");
        // Unknown enum VALUES accept (rc 0) and fail safe to the CPU arm's
        // conventions (wrap -> ClampToEdge, filters -> Nearest).
        CHECK(nh3d_set_atlas_sampler_3d(12345, 12345, 54321, 777) == 0, "SA5 unknown enums ACCEPTED (fail-safe) rc");
        {
            static uint8_t safr5u[W * H * 4];
            CHECK(SA_DRAW(sarq) == 0, "SA5 unknown-enum draw rc");
            CHECK(nh_composite() == 0, "SA5 unknown-enum composite");
            CHECK(nh_copy_pixels(safr5u, (size_t)(W * H * 4)) == 0, "SA5 unknown-enum copy");
            // The fail-safe CLAMP wrapping sends the wrap-region probe to the
            // clamped-edge GRAY (the unknown-wrap -> ClampToEdge mirror pinned;
            // the NEAREST fail-safe filters keep the solid-tile read exact).
            CHECK(UPXC(safr5u, 44, 4, 2) == 128 && UPXC(safr5u, 44, 4, 1) == 128 && UPXC(safr5u, 44, 4, 0) == 128,
                  "SA5 unknown wrap fails safe to ClampToEdge (wrap-region probe reads the clamped-edge GRAY)");
        }
        // The full clear cycle: every sampler back to the host-owned defaults.
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "SA5 atlas clear rc");
        CHECK(nh3d_clear_slot_sampler_3d(0) == 0, "SA5 slot MR clear idempotent rc");
        CHECK(nh3d_clear_slot_sampler_3d(1) == 0, "SA5 slot NRM clear idempotent rc");
        CHECK(nh3d_clear_slot_sampler_3d(2) == 0, "SA5 slot OCC clear idempotent rc");
        CHECK(nh3d_clear_slot_sampler_3d(3) == 0, "SA5 slot EMI clear rc");
        // The restore draw runs under the SAME carrier state as the safr0
        // baseline (unlit ON, emission zero, no slots) -> the comparison is
        // structural (same pipeline path, same uploads, default samplers).
        static uint8_t safr5r[W * H * 4];
        CHECK(MA_DRAW(malA, 0.5f) == 0, "SA5 restore draw rc");
        CHECK(nh_composite() == 0, "SA5 restore composite");
        CHECK(nh_copy_pixels(safr5r, (size_t)(W * H * 4)) == 0, "SA5 restore copy");
        int sa5r = 0;
        for (size_t k = 0; k < sizeof(safr0); k++) { if (safr0[k] != safr5r[k]) sa5r++; }
        printf("[hdcheck] SA5 restore framediff=%d\n", sa5r);
        CHECK(sa5r == 0, "SA5 full clear cycle restores the baseline frame BYTE-IDENTICALLY");
        CHECK(nh3d_error_gen() == sagen0, "SA5 error counter unchanged across the whole section");
        // Terminal hygiene: unlit off + the default material state (the house
        // convention - the process ends clean).
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "SA5 unlit off rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "SA5 material restore rc");
    }

    // SECTION SU (Arc C part 14): GPU MULTI-UV - the import arc's top remaining
    // item post-R139 ("GPU multi-UV [host vertex-layout follow-up]"). The CPU
    // lane carried uv1 end-to-end since R139 but BOTH GPU layouts (stride-32/48)
    // skipped it; mesh_flatten_uv1's stride-60 stream (pos3 nrm3 uv2 tan4 uv1_2
    // + the presence flag) now crosses nh_draw_mesh_uv1_3d, whose split-when-
    // inert routing renders uv1-bearing meshes IDENTICALLY to their twins
    // whenever no routing is requested, and whose ACTIVE path draws through the
    // multi-UV variant (fs_mesh_pbr_uv1: the fs_mesh_pbr kernel with the MR/
    // OCC/EMI sampling coordinates routed through select(uv0, uv1) on the UvcU
    // flags). WITNESS CARRIER: UNLIT under PBR ON - the early return sits
    // BEFORE the shadow sample AND the ambient term, and the PBR stage reads
    // the albedo from MatU (NOT the atlas), so with albedo (0,0,0) the output
    // reduces to emv = emission_factor x emi_texel EXACTLY (shadow-state-
    // independent; integer-exact under the white... no - under the witness
    // texture's pure integers). SCENE: the TG on-axis quad (center origin,
    // z=0, half-size 1.5, +Z normals, CCW winding; camera E=(0,0,7); light
    // malA; ambient 0) with uv0=(0.25,0.5) -> the EMI texture's LEFT half
    // (RED) and uv1=(0.75,0.5) -> its RIGHT half (BLUE); the tan lanes ride
    // the ABSENT sentinel (0,0,0,0 - the mesh carries no tangents; the DECLARED-
    // BUT-IGNORED tan attribute moves no pixel, the P0 probe's proof). PIXEL-
    // BUFFER CONTRACT (the TG lesson): every synthetic slot buffer spans w*h*4
    // bytes (the 64x64 uploads are structurally aligned at 256 bpr).
    {
        int sugen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams (stride-60 + the stride-32 twin + the partial twin)
        static float uv1v[4 * 15];
        static float uv32[4 * 8];
        static float uv1p[4 * 15];
        static float uv1n[4 * 15];
        static uint16_t suidx[6];
        {
            static const float xs[4] = { -1.5f, 1.5f, 1.5f, -1.5f };
            static const float ys[4] = { -1.5f, -1.5f, 1.5f, 1.5f };
            for (int k = 0; k < 4; k++) {
                float *p = uv1v + k * 15;
                p[0] = xs[k]; p[1] = ys[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = 0.25f; p[7] = 0.5f;                          // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.75f; p[13] = 0.5f;                        // uv1 -> BLUE half
                p[14] = 1.0f;                                       // presence flag
            }
            suidx[0] = 0; suidx[1] = 1; suidx[2] = 2; suidx[3] = 0; suidx[4] = 2; suidx[5] = 3;
        }
        for (int k = 0; k < 4; k++) memcpy(uv32 + k * 8, uv1v + k * 15, 32u);
        memcpy(uv1p, uv1v, sizeof(uv1v));
        uv1p[2 * 15 + 14] = 0.0f;   // vertex 2's flag cleared -> the gate fails
        memcpy(uv1n, uv1v, sizeof(uv1v));
        for (int k = 0; k < 4; k++) uv1n[k * 15 + 14] = 0.0f;   // uv1-less twin
        // ---- vp (the TG on-axis shape) ----
        static float suP[16], suV[16], suvp[16];
        perspective(suP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(suV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(suvp, suP, suV);
        const uint64_t suvo[1] = { 0 }, suvn[1] = { 4 }, suioff[1] = { 0 }, suic[1] = { 6 };
        // ---- carrier state: PBR ON + UNLIT ON + albedo BLACK + emission WHITE
        // (out = emv = emi_texel EXACTLY); the routing flags all CLEAR.
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 1.0f, 1.0f) == 0, "SU0 material (black albedo) rc");
        CHECK(nh3d_set_material_emission_3d(1.0f, 1.0f, 1.0f) == 0, "SU0 emission white rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "SU0 unlit ON (the witness carrier) rc");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "SU0 PBR ON (the routing precondition) rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "SU0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "SU0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "SU0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "SU0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "SU0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "SU0 EMI route clear rc");
        // SU0b. SETTER BATTERY (fail-closed; NO mutation). ARC C PART 15 PIN
        // FLIP (justified - the R138 two-pin-flip precedent): the kind-1 refusal
        // that pinned the composed-variant deferral LIFTS now that the composed
        // tan+uv1 variant landed - the kind-1 set/clear pair ACCEPTS (rc 0, the
        // LIFT witness; cleared IMMEDIATELY so SU1-SU5's draws see the pre-part-
        // 15 module state byte-identically - the composition witnesses live in
        // section TV below). Unknown kinds / bad `on` / NULL host still refuse.
        CHECK(nh3d_set_slot_uv1_3d(1, 1) == 0, "SU0b kind 1 (NRM) ACCEPTED (part-15 lift)");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "SU0b kind 1 clear rc");
        CHECK(nh3d_set_slot_uv1_3d(4, 1) == 1, "SU0b kind 4 REFUSED");
        CHECK(nh3d_set_slot_uv1_3d(-1, 1) == 1, "SU0b kind -1 REFUSED");
        CHECK(nh3d_set_slot_uv1_3d(3, 2) == 1, "SU0b on=2 REFUSED");
        CHECK(nh3d_set_slot_uv1(NULL, 3, 1) == 1, "SU0b NULL host core REFUSED");
        // ---- the witness textures: EMI = left RED / right BLUE; MR = left
        // (0,0,255) [b=1,g=0] / right (255,255,255) [b=1,g=1]. Both span w*h*4.
        static uint8_t suemi[64 * 64 * 4];
        static uint8_t sumr[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { suemi[i] = 255; suemi[i+1] = 0; suemi[i+2] = 0; }
                else        { suemi[i] = 0;   suemi[i+1] = 0; suemi[i+2] = 255; }
                suemi[i+3] = 255;
                if (x < 32) { sumr[i] = 0;   sumr[i+1] = 0; sumr[i+2] = 255; }
                else        { sumr[i] = 255; sumr[i+1] = 255; sumr[i+2] = 255; }
                sumr[i+3] = 255;
            }
        }
        CHECK(nh3d_set_slot_texture_3d(3, suemi, 64, 64) == 0, "SU0 EMI upload rc");
        CHECK(nh3d_set_slot_texture_3d(0, sumr, 64, 64) == 0, "SU0 MR upload rc");
        #define SU_UV1_DRAW(stream, light3, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, suidx, 6, suvp, (light3), (amb), (clear))
        #define SU_PLAIN_DRAW(light3, amb, clear) \
            nh3d_draw_mesh_list_3d(uv32, 4, suidx, 6, suvo, suvn, suioff, suic, 1, \
                                   suvp, (light3), (amb), (clear))
        // SU1. PLUMBING-INERTNESS (the pin): the uv1-bearing stream through the
        // uv1 entry (NO routing flags - the split path delegates to the tan
        // entry, whose own gate/split lands on the standard chain) renders
        // IDENTICALLY to (a) its stride-32 twin through the plain entry and
        // (b) its uv1-less twin (all flags 0) through the uv1 entry. The center
        // pixel anchors the carrier: emi_texel(uv0) = RED EXACTLY (the standard
        // stage samples EMI through uv0 - the pre-part-14 behavior verbatim).
        static uint8_t sufr1a[W * H * 4], sufr1b[W * H * 4], sufr1c[W * H * 4];
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 0, "SU1 uv1-entry draw rc");
        CHECK(nh_composite() == 0, "SU1 composite");
        CHECK(nh_copy_pixels(sufr1a, (size_t)(W * H * 4)) == 0, "SU1 copy");
        CHECK(SU_PLAIN_DRAW(malA, 0.0f, 1) == 0, "SU1 twin draw rc");
        CHECK(nh_composite() == 0, "SU1 twin composite");
        CHECK(nh_copy_pixels(sufr1b, (size_t)(W * H * 4)) == 0, "SU1 twin copy");
        CHECK(SU_UV1_DRAW(uv1n, malA, 0.0f, 1) == 0, "SU1 uv1-less draw rc");
        CHECK(nh_composite() == 0, "SU1 uv1-less composite");
        CHECK(nh_copy_pixels(sufr1c, (size_t)(W * H * 4)) == 0, "SU1 uv1-less copy");
        int su1ab = 0, su1ac = 0;
        for (size_t k = 0; k < sizeof(sufr1a); k++) { if (sufr1a[k] != sufr1b[k]) su1ab++; }
        for (size_t k = 0; k < sizeof(sufr1a); k++) { if (sufr1a[k] != sufr1c[k]) su1ac++; }
        printf("[hdcheck] SU1 inertness framediff vs-twin=%d vs-uv1less=%d\n", su1ab, su1ac);
        CHECK(su1ab == 0, "SU1 uv1 render identical to the stride-32 twin (split delegation)");
        CHECK(su1ac == 0, "SU1 uv1-bearing render identical to its uv1-less twin (flag inert)");
        int su1_i = (32 * W + 32) * 4;
        CHECK(sufr1a[su1_i + 2] == 255 && sufr1a[su1_i + 1] == 0 && sufr1a[su1_i + 0] == 0,
              "SU1 carrier anchor: center pixel = emi_texel(uv0) = RED EXACTLY (standard stage)");
        // SU2. DISCRIMINATION (the consumption proof): route EMI to uv1 -> the
        // active variant samples the RIGHT half (BLUE) EXACTLY; the frame DIFFERS
        // from the inert frame; clearing the flag restores RED (the flag is
        // consumed bidirectionally - not baked into the stream or the pipeline).
        CHECK(nh3d_set_slot_uv1_3d(3, 1) == 0, "SU2 EMI route ON rc");
        static uint8_t sufr2[W * H * 4];
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 0, "SU2 active draw rc");
        CHECK(nh_composite() == 0, "SU2 composite");
        CHECK(nh_copy_pixels(sufr2, (size_t)(W * H * 4)) == 0, "SU2 copy");
        CHECK(sufr2[su1_i + 2] == 0 && sufr2[su1_i + 1] == 0 && sufr2[su1_i + 0] == 255,
              "SU2 uv1-routed EMI samples the RIGHT half: center pixel = BLUE EXACTLY");
        int su2d = 0;
        for (size_t k = 0; k < sizeof(sufr1a); k++) { if (sufr1a[k] != sufr2[k]) su2d++; }
        printf("[hdcheck] SU2 discrimination framediff=%d\n", su2d);
        CHECK(su2d > 0, "SU2 uv1 routing CONSUMED (frame differs from the inert frame)");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "SU2 EMI route OFF rc");
        static uint8_t sufr2b[W * H * 4];
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 0, "SU2 restored draw rc");
        CHECK(nh_composite() == 0, "SU2 restored composite");
        CHECK(nh_copy_pixels(sufr2b, (size_t)(W * H * 4)) == 0, "SU2 restored copy");
        int su2r = 0;
        for (size_t k = 0; k < sizeof(sufr1a); k++) { if (sufr1a[k] != sufr2b[k]) su2r++; }
        printf("[hdcheck] SU2 restore framediff=%d\n", su2r);
        CHECK(su2r == 0, "SU2 flag-off restores the inert frame BYTE-IDENTICALLY (bidirectional)");
        // SU3. REFUSAL BATTERY (fail-closed; frame untouched): a PARTIAL-uv1
        // stream with the EMI route ON refuses (rc 1 - the standard chain would
        // sample the routed slot onto uv0, the silent-wrong class); PBR OFF with
        // the route ON refuses too. The post-refusal redraw equals the pre-
        // refusal frame byte-identically (no GPU work submitted).
        static uint8_t sufr3a[W * H * 4], sufr3b[W * H * 4];
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 0, "SU3 pre-draw rc");
        CHECK(nh_composite() == 0, "SU3 pre composite");
        CHECK(nh_copy_pixels(sufr3a, (size_t)(W * H * 4)) == 0, "SU3 pre copy");
        CHECK(nh3d_set_slot_uv1_3d(3, 1) == 0, "SU3 EMI route ON rc");
        CHECK(SU_UV1_DRAW(uv1p, malA, 0.0f, 1) == 1, "SU3 partial-uv1 + route REFUSED");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "SU3 PBR off rc");
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 1, "SU3 PBR-off + route REFUSED");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "SU3 PBR on restore rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "SU3 EMI route OFF rc");
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 0, "SU3 post-draw rc");
        CHECK(nh_composite() == 0, "SU3 post composite");
        CHECK(nh_copy_pixels(sufr3b, (size_t)(W * H * 4)) == 0, "SU3 post copy");
        int su3d = 0;
        for (size_t k = 0; k < sizeof(sufr3a); k++) { if (sufr3a[k] != sufr3b[k]) su3d++; }
        printf("[hdcheck] SU3 refusal no-mutation framediff=%d\n", su3d);
        CHECK(su3d == 0, "SU3 refusals left the render byte-identical (no mutation)");
        // SU4. MR FLAG CONSUMPTION (per-kind independence, framediff-based):
        // under LIT PBR (unlit OFF; ambient 0.5; the MR texture's halves differ
        // in the G channel - roughness 0 vs 1 at metallic 1), flipping the MR
        // route flag CHANGES the frame (the mr_uv1 flag is consumed independently
        // of the EMI witness above; the GGX kernel is transcendental, so the
        // claim is framediff > 0, not exact bytes - both draws share the shadow
        // state, so the factor cancels in the comparison).
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "SU4 unlit OFF rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 1.0f, 1.0f) == 0, "SU4 material (white/m1/r1) rc");
        static uint8_t sufr4a[W * H * 4], sufr4b[W * H * 4];
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.5f, 1) == 0, "SU4 mr-off draw rc");
        CHECK(nh_composite() == 0, "SU4 mr-off composite");
        CHECK(nh_copy_pixels(sufr4a, (size_t)(W * H * 4)) == 0, "SU4 mr-off copy");
        CHECK(nh3d_set_slot_uv1_3d(0, 1) == 0, "SU4 MR route ON rc");
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.5f, 1) == 0, "SU4 mr-on draw rc");
        CHECK(nh_composite() == 0, "SU4 mr-on composite");
        CHECK(nh_copy_pixels(sufr4b, (size_t)(W * H * 4)) == 0, "SU4 mr-on copy");
        int su4d = 0;
        for (size_t k = 0; k < sizeof(sufr4a); k++) { if (sufr4a[k] != sufr4b[k]) su4d++; }
        printf("[hdcheck] SU4 mr-flag framediff=%d\n", su4d);
        CHECK(su4d > 0, "SU4 MR route flag CONSUMED (frame differs - per-kind independence)");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "SU4 MR route OFF rc");
        // SU5. DETERMINISM + terminal hygiene + the error counter STILL at the
        // baseline. The active-path frame re-rendered twice byte-identical AND
        // equal to the SU2 frame (no state drift across the section).
        CHECK(nh3d_set_slot_uv1_3d(3, 1) == 0, "SU5 EMI route ON rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "SU5 unlit ON rc");
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 1.0f, 1.0f) == 0, "SU5 material restore rc");
        static uint8_t sufr5a[W * H * 4], sufr5b[W * H * 4];
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 0, "SU5 twin 1 rc");
        CHECK(nh_composite() == 0, "SU5 twin 1 composite");
        CHECK(nh_copy_pixels(sufr5a, (size_t)(W * H * 4)) == 0, "SU5 twin 1 copy");
        CHECK(SU_UV1_DRAW(uv1v, malA, 0.0f, 1) == 0, "SU5 twin 2 rc");
        CHECK(nh_composite() == 0, "SU5 twin 2 composite");
        CHECK(nh_copy_pixels(sufr5b, (size_t)(W * H * 4)) == 0, "SU5 twin 2 copy");
        int su5d = 0, su5c = 0;
        for (size_t k = 0; k < sizeof(sufr5a); k++) { if (sufr5a[k] != sufr5b[k]) su5d++; }
        for (size_t k = 0; k < sizeof(sufr2); k++) { if (sufr2[k] != sufr5a[k]) su5c++; }
        printf("[hdcheck] SU5 determinism framediff=%d vs-su2 framediff=%d\n", su5d, su5c);
        CHECK(su5d == 0, "SU5 twin renders byte-identical (determinism)");
        CHECK(su5c == 0, "SU5 frame matches the SU2 active frame (no state drift)");
        CHECK(nh3d_error_gen() == sugen0, "SU5 error counter unchanged across the whole section");
        // Terminal hygiene: clear the routes + slot textures + the carrier state.
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "SU5 EMI route clear rc");
        CHECK(nh3d_clear_slot_texture_3d(3) == 0, "SU5 EMI texture clear rc");
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "SU5 MR texture clear rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "SU5 unlit off rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "SU5 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "SU5 emission restore rc");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "SU5 PBR off rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "SU5 alpha restore rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "SU5 occ strength restore rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "SU5 nrm scale restore rc");
    }

    // TV. Arc C part 15: COMPOSED tan+uv1 shader variant - the kind-1 re-entry
    // path (the shader arc's top remaining item post-R140). Runs LAST (R101-
    // R140 neutrality convention). The composition: ONE pipeline variant
    // (fs_mesh_pbr_tbn_uv1) carrying the R138 TBN prefix AND the R140 select()
    // routing - a stride-60 stream with BOTH tangents and uv1 consumes normal
    // mapping AND uv1 slot discrimination in a single draw. SCENE: the TG on-
    // axis quad (center origin, z=0, half-size 1.5, +Z normals, CCW winding;
    // camera E=(0,0,7); light malA; ambient 0) with the stride-60 stream
    // carrying T = (1,0,0), w = +1 (the TG tangent vocabulary), uv0 = (0.25,0.5)
    // -> the NRM texture's LEFT half (flat blue (128,128,255), the TG3 near-
    // identity anchor) and uv1 = (0.75,0.5) -> its RIGHT half (red-dominant
    // tilt (255,128,255), the TG4 texel). SHADOW PREMISE (the TG/MA0/MB0/ST
    // precedent): the map is ALL-LIT (recreated cleared 1.0, never rendered
    // since - no section between TG and TV renders a shadow map). The kernel
    // oracle is the harness's own tg_tbn + pbr_oracle pair fed with the ROUTED
    // texel - the TG3/TG4 oracles TRANSLATED verbatim (the P0 probe confirmed
    // the translation: its frame B center B=181 == TG4's measured value). The
    // MR route rides as the zero-confounding trigger (solid white texture -
    // both halves sample identically; the per-kind MR independence is SU4's
    // witness on the multi-UV variant). PIXEL-BUFFER CONTRACT (the TG lesson):
    // every synthetic slot buffer spans w*h*4 bytes (the 64x64 uploads are
    // structurally aligned at 256 bpr).
    {
        int tvgen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams (stride-60 + the partial-tangent twin) ----
        static float tvv[4 * 15];
        static float tvp[4 * 15];
        static uint16_t tvi[6];
        {
            static const float xs[4] = { -1.5f, 1.5f, 1.5f, -1.5f };
            static const float ys[4] = { -1.5f, -1.5f, 1.5f, 1.5f };
            for (int k = 0; k < 4; k++) {
                float *p = tvv + k * 15;
                p[0] = xs[k]; p[1] = ys[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = 0.25f; p[7] = 0.5f;                          // uv0 -> LEFT half
                p[8] = 1.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 1.0f; // T = +X, w = +1
                p[12] = 0.75f; p[13] = 0.5f;                        // uv1 -> RIGHT half
                p[14] = 1.0f;                                       // presence flag
            }
            tvi[0] = 0; tvi[1] = 1; tvi[2] = 2; tvi[3] = 0; tvi[4] = 2; tvi[5] = 3;
        }
        memcpy(tvp, tvv, sizeof(tvv));
        tvp[2 * 15 + 11] = 0.0f;   // vertex 2's tangent w cleared -> the gate fails
        // ---- vp (the TG on-axis shape) ----
        static float tvP[16], tvV[16], tvvp[16];
        perspective(tvP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(tvV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(tvvp, tvP, tvV);
        // ---- carrier state: LIT PBR (the TBN block rides BELOW the unlit
        // early return - unlit would skip it), albedo WHITE, metallic 0,
        // roughness 1, emission BLACK, ambient 0; the routing flags all CLEAR.
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "TV0 material (white/m0/r1) rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "TV0 emission black rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "TV0 unlit OFF rc");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "TV0 PBR ON rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "TV0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "TV0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "TV0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "TV0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "TV0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "TV0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "TV0 EMI route clear rc");
        // TV0b. SETTER BATTERY (the kind-1 LIFT witnessed here too): kind 1
        // set/clear ACCEPTS (rc 0 - the part-15 lift; SU0b carries the flip
        // pin), unknown kinds / bad `on` / NULL host still refuse.
        CHECK(nh3d_set_slot_uv1_3d(1, 1) == 0, "TV0b kind 1 (NRM) ACCEPTED (lift)");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "TV0b kind 1 clear rc");
        CHECK(nh3d_set_slot_uv1_3d(4, 1) == 1, "TV0b kind 4 REFUSED");
        CHECK(nh3d_set_slot_uv1_3d(3, 2) == 1, "TV0b on=2 REFUSED");
        CHECK(nh3d_set_slot_uv1(NULL, 1, 1) == 1, "TV0b NULL host core REFUSED");
        // ---- the witness textures: NRM = left flat-blue / right red-tilt;
        // MR = solid white (the zero-confounding trigger). Both span w*h*4.
        static uint8_t tvnrm[64 * 64 * 4];
        static uint8_t tvmr[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                tvmr[i] = 255; tvmr[i+1] = 255; tvmr[i+2] = 255; tvmr[i+3] = 255;
                if (x < 32) { tvnrm[i] = 128; tvnrm[i+1] = 128; tvnrm[i+2] = 255; }
                else        { tvnrm[i] = 255; tvnrm[i+1] = 128; tvnrm[i+2] = 255; }
                tvnrm[i+3] = 255;
            }
        }
        CHECK(nh3d_set_slot_texture_3d(1, tvnrm, 64, 64) == 0, "TV0 NRM upload rc");
        CHECK(nh3d_set_slot_texture_3d(0, tvmr, 64, 64) == 0, "TV0 MR upload rc");
        #define TV_DRAW(stream, light3, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, tvi, 6, tvvp, (light3), (amb), (clear))
        // TV1. COMPOSITION CONSUMPTION (the core witness): the MR route ON
        // triggers the composed path (NRM consumption active: tangents + bound
        // NRM); kind-1 OFF -> the NRM samples via uv0 (LEFT, flat blue, near-
        // identity); kind-1 ON -> via uv1 (RIGHT, red tilt). The SAME pipeline
        // consumes BOTH mechanisms: frame A matches the TG3-translated oracle,
        // frame B the TG4-translated oracle, and the pair DIFFERS beyond the
        // near-identity band (a dead TBN block OR a dead select() routing each
        // collapses it - the P0 probe's joint-proof shape, landed GPU-side).
        CHECK(nh3d_set_slot_uv1_3d(0, 1) == 0, "TV1 MR route ON rc");
        static uint8_t tvfr1a[W * H * 4], tvfr1b[W * H * 4];
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 0, "TV1 frame A draw rc");
        CHECK(nh_composite() == 0, "TV1 composite A");
        CHECK(nh_copy_pixels(tvfr1a, (size_t)(W * H * 4)) == 0, "TV1 copy A");
        CHECK(nh3d_set_slot_uv1_3d(1, 1) == 0, "TV1 NRM route ON rc");
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 0, "TV1 frame B draw rc");
        CHECK(nh_composite() == 0, "TV1 composite B");
        CHECK(nh_copy_pixels(tvfr1b, (size_t)(W * H * 4)) == 0, "TV1 copy B");
        int tv1_i = (32 * W + 32) * 4;
        uint8_t tv_r1a = tvfr1a[tv1_i + 2], tv_g1a = tvfr1a[tv1_i + 1], tv_b1a = tvfr1a[tv1_i];
        uint8_t tv_r1b = tvfr1b[tv1_i + 2], tv_g1b = tvfr1b[tv1_i + 1], tv_b1b = tvfr1b[tv1_i];
        // Oracle A: the flat-blue (uv0) perturbed frame. Oracle B: the red-tilt
        // (uv1) perturbed frame - the TG3/TG4 oracle pair translated verbatim.
        float tvnx, tvny, tvnz, tvo1[3];
        tg_tbn(128.0f / 255.0f, 128.0f / 255.0f, 255.0f / 255.0f, 1.0f, 1.0f, &tvnx, &tvny, &tvnz);
        pbr_oracle(1.0f, 1.0f, 1.0f, tvnx, tvny, tvnz, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, tvo1);
        uint8_t tver1a = (uint8_t)fminf(255.0f, fmaxf(0.0f, tvo1[0] * 255.0f + 0.5f));
        uint8_t tveg1a = (uint8_t)fminf(255.0f, fmaxf(0.0f, tvo1[1] * 255.0f + 0.5f));
        uint8_t tveb1a = (uint8_t)fminf(255.0f, fmaxf(0.0f, tvo1[2] * 255.0f + 0.5f));
        int tv1a_d = abs((int)tv_r1a - (int)tver1a) <= 1 && abs((int)tv_g1a - (int)tveg1a) <= 1 && abs((int)tv_b1a - (int)tveb1a) <= 1;
        tg_tbn(255.0f / 255.0f, 128.0f / 255.0f, 255.0f / 255.0f, 1.0f, 1.0f, &tvnx, &tvny, &tvnz);
        pbr_oracle(1.0f, 1.0f, 1.0f, tvnx, tvny, tvnz, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, tvo1);
        uint8_t tver1b = (uint8_t)fminf(255.0f, fmaxf(0.0f, tvo1[0] * 255.0f + 0.5f));
        uint8_t tveg1b = (uint8_t)fminf(255.0f, fmaxf(0.0f, tvo1[1] * 255.0f + 0.5f));
        uint8_t tveb1b = (uint8_t)fminf(255.0f, fmaxf(0.0f, tvo1[2] * 255.0f + 0.5f));
        int tv1b_d = abs((int)tv_r1b - (int)tver1b) <= 1 && abs((int)tv_g1b - (int)tveg1b) <= 1 && abs((int)tv_b1b - (int)tveb1b) <= 1;
        int tv1d = 0;
        for (size_t k = 0; k < sizeof(tvfr1a); k++) { if (tvfr1a[k] != tvfr1b[k]) tv1d++; }
        printf("[hdcheck] TV1 composed oracleA=%d oracleB=%d framediff=%d px=(%d,%d,%d) orc=(%d,%d,%d) pxB=(%d,%d,%d) orcB=(%d,%d,%d)\n",
               tv1a_d, tv1b_d, tv1d, tv_r1a, tv_g1a, tv_b1a, tver1a, tveg1a, tveb1a,
               tv_r1b, tv_g1b, tv_b1b, tver1b, tveg1b, tveb1b);
        CHECK(tv1a_d, "TV1 frame A (uv0 flat-blue) matches the TG3-translated oracle (+-1)");
        CHECK(tv1b_d, "TV1 frame B (uv1 red-tilt) matches the TG4-translated oracle (+-1)");
        CHECK(tv1d > 8, "TV1 composition CONSUMED (TBN + select routing differ beyond the near-identity band)");
        // TV1b. BIDIRECTIONAL CONSUMPTION: clearing the kind-1 flag restores
        // frame A BYTE-IDENTICALLY (the flag is consumed, not baked into the
        // stream or the pipeline - the SU2 discipline carried over).
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "TV1b NRM route OFF rc");
        static uint8_t tvfr1c[W * H * 4];
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 0, "TV1b restored draw rc");
        CHECK(nh_composite() == 0, "TV1b restored composite");
        CHECK(nh_copy_pixels(tvfr1c, (size_t)(W * H * 4)) == 0, "TV1b restored copy");
        int tv1r = 0;
        for (size_t k = 0; k < sizeof(tvfr1a); k++) { if (tvfr1a[k] != tvfr1c[k]) tv1r++; }
        printf("[hdcheck] TV1b restore framediff=%d\n", tv1r);
        CHECK(tv1r == 0, "TV1b flag-off restores frame A BYTE-IDENTICALLY (bidirectional)");
        // TV2. REFUSAL BATTERY (fail-closed; frame untouched): the composed
        // path's requested-but-failed activations refuse (the R140 discipline):
        // (a) kind-1 ON + PARTIAL-tangent stream -> rc 1 (the TBN block cannot
        // run without valid tangents - the request cannot be honored); (b)
        // kind-1 ON + NRM CLEARED (white default) -> rc 1 (the white default
        // decodes to a NON-identity perturbation - the silent-wrong class);
        // (c) PBR OFF + kind-1 ON -> rc 1 (the generic gate). The clears/
        // rebinds in between EXERCISE the extended rebuild paths (the composed
        // variant's bind group joins the slot-rebuild seventh capture site).
        // The post-refusal redraw equals the pre-refusal frame byte-identically
        // (no GPU work submitted by the refusals).
        static uint8_t tvfr2a[W * H * 4], tvfr2b[W * H * 4];
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 0, "TV2 pre-draw rc");
        CHECK(nh_composite() == 0, "TV2 pre composite");
        CHECK(nh_copy_pixels(tvfr2a, (size_t)(W * H * 4)) == 0, "TV2 pre copy");
        CHECK(nh3d_set_slot_uv1_3d(1, 1) == 0, "TV2 NRM route ON rc");
        CHECK(TV_DRAW(tvp, malA, 0.0f, 1) == 1, "TV2 partial-tangent + kind-1 REFUSED");
        CHECK(nh3d_clear_slot_texture_3d(1) == 0, "TV2 NRM clear rc (rebuild path exercised)");
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 1, "TV2 NRM-unbound + kind-1 REFUSED");
        CHECK(nh3d_set_slot_texture_3d(1, tvnrm, 64, 64) == 0, "TV2 NRM rebind rc");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "TV2 PBR off rc");
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 1, "TV2 PBR-off + kind-1 REFUSED");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "TV2 PBR on restore rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "TV2 NRM route OFF rc");
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 0, "TV2 post-draw rc");
        CHECK(nh_composite() == 0, "TV2 post composite");
        CHECK(nh_copy_pixels(tvfr2b, (size_t)(W * H * 4)) == 0, "TV2 post copy");
        int tv2d = 0;
        for (size_t k = 0; k < sizeof(tvfr2a); k++) { if (tvfr2a[k] != tvfr2b[k]) tv2d++; }
        printf("[hdcheck] TV2 refusal no-mutation framediff=%d\n", tv2d);
        CHECK(tv2d == 0, "TV2 refusals left the render byte-identical (no mutation)");
        // TV3. DETERMINISM + terminal hygiene + the error counter STILL at the
        // section baseline. The frame B config re-rendered twice byte-identical
        // AND equal to TV1's frame B (no state drift across the section).
        CHECK(nh3d_set_slot_uv1_3d(1, 1) == 0, "TV3 NRM route ON rc");
        static uint8_t tvfr3a[W * H * 4], tvfr3b[W * H * 4];
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 0, "TV3 twin 1 rc");
        CHECK(nh_composite() == 0, "TV3 twin 1 composite");
        CHECK(nh_copy_pixels(tvfr3a, (size_t)(W * H * 4)) == 0, "TV3 twin 1 copy");
        CHECK(TV_DRAW(tvv, malA, 0.0f, 1) == 0, "TV3 twin 2 rc");
        CHECK(nh_composite() == 0, "TV3 twin 2 composite");
        CHECK(nh_copy_pixels(tvfr3b, (size_t)(W * H * 4)) == 0, "TV3 twin 2 copy");
        int tv3d = 0, tv3c = 0;
        for (size_t k = 0; k < sizeof(tvfr3a); k++) { if (tvfr3a[k] != tvfr3b[k]) tv3d++; }
        for (size_t k = 0; k < sizeof(tvfr1b); k++) { if (tvfr1b[k] != tvfr3a[k]) tv3c++; }
        printf("[hdcheck] TV3 determinism framediff=%d vs-tv1b framediff=%d\n", tv3d, tv3c);
        CHECK(tv3d == 0, "TV3 twin renders byte-identical (determinism)");
        CHECK(tv3c == 0, "TV3 frame matches the TV1 frame B (no state drift)");
        CHECK(nh3d_error_gen() == tvgen0, "TV3 error counter unchanged across the whole section");
        // Terminal hygiene: clear the routes + slot textures + the carrier state.
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "TV3 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "TV3 NRM route clear rc");
        CHECK(nh3d_clear_slot_texture_3d(1) == 0, "TV3 NRM texture clear rc");
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "TV3 MR texture clear rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "TV3 unlit off rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "TV3 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "TV3 emission restore rc");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "TV3 PBR off rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "TV3 alpha restore rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "TV3 occ strength restore rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "TV3 nrm scale restore rc");
    }

    // SECTION BU (Arc C part 16): GPU BASE-COLOR atlas texCoord routing - the
    // shader arc's "real adjacent gap" post-R141 closed ("BaseColor atlas
    // texCoord routing GPU-side (CPU-wired since R140; GPU-unwired)"). The
    // R140 CPU arm wired Sw3DMat.base_tex_uv1 (bu/bv = if base_tex_uv1 { su1/
    // sv1 } else { su/sv }; condition use_tex && (!base_tex_uv1 || uv1_tri_ok);
    // INERT-to-factors-only on gate failure); this section mirrors those
    // semantics GPU-side: the base_tex_uv1 module state routes the base-color
    // atlas sample to uv1 inside the two stride-60 variants (fs_mesh_pbr_uv1 /
    // fs_mesh_pbr_tbn_uv1 - the ONLY stages carrying both a uv1 interpolant
    // and the binding-15 UvcU; the signal rides the uniform's FIFTH field @16,
    // INDEPENDENT of the four slot flags - glTF's baseColorTexture.texCoord is
    // its OWN field). WITNESS CARRIER: UNLIT under PBR ON with albedo WHITE +
    // emission ZERO - out = base + emv = (1,1,1) x btex + 0 = btex EXACTLY
    // (x * 1.0 IEEE-exact; the shadow/ambient terms never run under unlit).
    // SCENE: the SU/TG on-axis quad (center origin, z=0, half-size 1.5, +Z
    // normals, CCW; camera E=(0,0,7); light malA; ambient 0) with uv0=(0.25,
    // 0.5) -> the ATLAS's LEFT half (RED) and uv1=(0.75,0.5) -> its RIGHT half
    // (BLUE); the atlas carries the witness texture (nh_upload_atlas + the
    // sampler-set rebuild trigger - the sam witness's ordering-safe shape; 64
    // wide is STRUCTURAL, 256-aligned bpr). ORACLES: flag OFF -> WHITE (the
    // pre-part-16 W3 behavior - no atlas sampling); flag ON + gate pass -> BLUE
    // EXACTLY (uv1 routing consumed); flag ON + gate FAIL (uv1-less twin) ->
    // WHITE BYTE-IDENTICAL to the OFF frame (the R140 CPU arm's INERT-to-
    // factors-only outcome - NEVER a uv0 landing: the red half would show if
    // the gate leaked); the binary lane (stride-32, PBR OFF) samples the SAME
    // atlas through uv0 -> RED EXACTLY (the uv0-vs-uv1 discrimination pair:
    // RED != BLUE proves the base texture samples DIFFERENTLY under the two UV
    // sets). BGRA read order: [+0]=B [+1]=G [+2]=R [+3]=A.
    {
        int bugen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams (stride-60 + the uv1-less twin + the stride-32 twin)
        static float buv[4 * 15];
        static float bun[4 * 15];
        static float bu32[4 * 8];
        static uint16_t buidx[6];
        {
            static const float xs[4] = { -1.5f, 1.5f, 1.5f, -1.5f };
            static const float ys[4] = { -1.5f, -1.5f, 1.5f, 1.5f };
            for (int k = 0; k < 4; k++) {
                float *p = buv + k * 15;
                p[0] = xs[k]; p[1] = ys[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = 0.25f; p[7] = 0.5f;                           // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.75f; p[13] = 0.5f;                         // uv1 -> BLUE half
                p[14] = 1.0f;                                        // presence flag
            }
            buidx[0] = 0; buidx[1] = 1; buidx[2] = 2; buidx[3] = 0; buidx[4] = 2; buidx[5] = 3;
        }
        memcpy(bun, buv, sizeof(buv));
        for (int k = 0; k < 4; k++) bun[k * 15 + 14] = 0.0f;   // uv1-less twin (gate fails)
        for (int k = 0; k < 4; k++) memcpy(bu32 + k * 8, buv + k * 15, 32u);
        // ---- vp (the SU on-axis shape) ----
        static float buP[16], buV[16], buvp[16];
        perspective(buP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(buV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(buvp, buP, buV);
        const uint64_t buvo[1] = { 0 }, bsvn[1] = { 4 }, buioff[1] = { 0 }, buic[1] = { 6 };
        // ---- carrier state: PBR ON + UNLIT ON + albedo WHITE + emission ZERO
        // (out = btex EXACTLY); every routing flag CLEAR; base flag OFF (the
        // default - set explicitly for clarity).
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BU0 material (white albedo) rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BU0 emission zero rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "BU0 unlit ON (the witness carrier) rc");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "BU0 PBR ON (the routing precondition) rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BU0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BU0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BU0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BU0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "BU0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BU0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "BU0 EMI route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BU0 base route clear rc");
        // BU0b. SETTER BATTERY (fail-closed; NO mutation).
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BU0b base route ACCEPTED");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BU0b base route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(2) == 1, "BU0b on=2 REFUSED");
        CHECK(nh3d_set_material_base_tex_uv1_3d(-1) == 1, "BU0b on=-1 REFUSED");
        CHECK(nh3d_set_material_base_tex_uv1(NULL, 1) == 1, "BU0b NULL host core REFUSED");
        // ---- the witness atlas: left RED / right BLUE (the GDG_U carrier's
        // layout verbatim). The upload replaces the atlas view WITHOUT a
        // bind-group rebuild; the sampler set below forces the recapture.
        static uint8_t buka[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { buka[i] = 255; buka[i+1] = 0;   buka[i+2] = 0; }
                else        { buka[i] = 0;   buka[i+1] = 0;   buka[i+2] = 255; }
                buka[i+3] = 255;
            }
        }
        CHECK(nh_upload_atlas(buka, 64, 64) == 1, "BU0 atlas upload rc");
        // The rebuild trigger (the sam witness's ordering-safe shape): the
        // neutral CLAMP+LINEAR enums == today's fixed convention expressed as
        // enums; the set recaptures the NEW atlas view in every live group.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BU0 atlas-sampler rebuild trigger rc");
        #define BU_DRAW(stream, light3, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, buidx, 6, buvp, (light3), (amb), (clear))
        #define BU_PLAIN_DRAW(light3, amb, clear) \
            nh3d_draw_mesh_list_3d(bu32, 4, buidx, 6, buvo, bsvn, buioff, buic, 1, \
                                   buvp, (light3), (amb), (clear))
        // BU1. DEFAULT frame (base OFF): the pre-part-16 W3 behavior - no
        // atlas sampling; out = factor = WHITE EXACTLY.
        static uint8_t bufr1[W * H * 4];
        CHECK(BU_DRAW(buv, malA, 0.0f, 1) == 0, "BU1 default draw rc");
        CHECK(nh_composite() == 0, "BU1 composite");
        CHECK(nh_copy_pixels(bufr1, (size_t)(W * H * 4)) == 0, "BU1 copy");
        int bu1_i = (32 * W + 32) * 4;
        CHECK(bufr1[bu1_i + 0] == 255 && bufr1[bu1_i + 1] == 255 && bufr1[bu1_i + 2] == 255 && bufr1[bu1_i + 3] == 255,
              "BU1 base OFF -> WHITE (the W3 default: no atlas sampling)");
        // BU2. DISCRIMINATION (base ON + gate pass): the base lane samples the
        // atlas through uv1 -> the RIGHT half BLUE EXACTLY; the frame DIFFERS
        // from the default frame (the routing is consumed).
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BU2 base route ON rc");
        static uint8_t bufr2[W * H * 4];
        CHECK(BU_DRAW(buv, malA, 0.0f, 1) == 0, "BU2 routed draw rc");
        CHECK(nh_composite() == 0, "BU2 composite");
        CHECK(nh_copy_pixels(bufr2, (size_t)(W * H * 4)) == 0, "BU2 copy");
        CHECK(bufr2[bu1_i + 0] == 255 && bufr2[bu1_i + 1] == 0 && bufr2[bu1_i + 2] == 0 && bufr2[bu1_i + 3] == 255,
              "BU2 base ON -> BLUE texel via uv1 (routing consumed, exact)");
        int bu2d = 0;
        for (size_t k = 0; k < sizeof(bufr1); k++) { if (bufr1[k] != bufr2[k]) bu2d++; }
        printf("[hdcheck] BU2 discrimination framediff=%d\n", bu2d);
        CHECK(bu2d > 0, "BU2 routed frame differs from the default frame (consumption)");
        // BU3. MESH-GATE INERT (the R140 CPU parity): the uv1-less twin + base
        // ON -> the gate fails -> INERT-to-factors-only: WHITE BYTE-IDENTICAL
        // to the default frame (NEVER a uv0 landing - the red half would show
        // if the gate leaked onto uv0).
        static uint8_t bufr3[W * H * 4];
        CHECK(BU_DRAW(bun, malA, 0.0f, 1) == 0, "BU3 gate-twin draw rc");
        CHECK(nh_composite() == 0, "BU3 composite");
        CHECK(nh_copy_pixels(bufr3, (size_t)(W * H * 4)) == 0, "BU3 copy");
        int bu3a = 0, bu3b = 0;
        for (size_t k = 0; k < sizeof(bufr1); k++) { if (bufr1[k] != bufr3[k]) bu3a++; }
        for (size_t k = 0; k < sizeof(bufr2); k++) { if (bufr2[k] != bufr3[k]) bu3b++; }
        printf("[hdcheck] BU3 gate-inert vs-default framediff=%d vs-routed framediff=%d\n", bu3a, bu3b);
        CHECK(bu3a == 0, "BU3 gate failure -> INERT factors-only (byte-identical to the default frame)");
        CHECK(bu3b > 0, "BU3 gate-inert frame differs from the routed frame (the gate is load-bearing)");
        // BU4. UV0-vs-UV1 CROSS-LANE DISCRIMINATION: the SAME atlas through
        // the BINARY lane (stride-32, PBR OFF) samples uv0 -> the LEFT half
        // RED EXACTLY (fs_mesh's unconditional uv0 consumption - the pre-
        // part-16 behavior verbatim). RED != BLUE: the base texture samples
        // DIFFERENTLY under the two UV sets (the discrimination requirement,
        // cross-lane translated).
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BU4 base route OFF rc");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BU4 PBR off rc");
        static uint8_t bufr4[W * H * 4];
        CHECK(BU_PLAIN_DRAW(malA, 0.0f, 1) == 0, "BU4 binary-lane draw rc");
        CHECK(nh_composite() == 0, "BU4 composite");
        CHECK(nh_copy_pixels(bufr4, (size_t)(W * H * 4)) == 0, "BU4 copy");
        CHECK(bufr4[bu1_i + 0] == 0 && bufr4[bu1_i + 1] == 0 && bufr4[bu1_i + 2] == 255 && bufr4[bu1_i + 3] == 255,
              "BU4 binary lane samples uv0 -> RED texel (exact; the uv0 baseline)");
        int bu4d = 0;
        for (size_t k = 0; k < sizeof(bufr2); k++) { if (bufr2[k] != bufr4[k]) bu4d++; }
        printf("[hdcheck] BU4 uv0-vs-uv1 framediff=%d\n", bu4d);
        CHECK(bu4d > 0, "BU4 uv0 (RED) != uv1 (BLUE) - the base texture samples differently per UV set");
        // BU5. RESTORE + DETERMINISM: base OFF restores the default frame
        // BYTE-IDENTICALLY (bidirectional); base ON twice renders byte-
        // identical AND equal to BU2's frame (no state drift across the
        // section - the TV3 shape).
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "BU5 PBR on restore rc");
        static uint8_t bufr5a[W * H * 4], bufr5b[W * H * 4], bufr5c[W * H * 4];
        CHECK(BU_DRAW(buv, malA, 0.0f, 1) == 0, "BU5 restored draw rc");
        CHECK(nh_composite() == 0, "BU5 restored composite");
        CHECK(nh_copy_pixels(bufr5a, (size_t)(W * H * 4)) == 0, "BU5 restored copy");
        int bu5r = 0;
        for (size_t k = 0; k < sizeof(bufr1); k++) { if (bufr1[k] != bufr5a[k]) bu5r++; }
        printf("[hdcheck] BU5 restore framediff=%d\n", bu5r);
        CHECK(bu5r == 0, "BU5 base OFF restores the default frame BYTE-IDENTICALLY (bidirectional)");
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BU5 base route ON rc");
        CHECK(BU_DRAW(buv, malA, 0.0f, 1) == 0, "BU5 twin 1 rc");
        CHECK(nh_composite() == 0, "BU5 twin 1 composite");
        CHECK(nh_copy_pixels(bufr5b, (size_t)(W * H * 4)) == 0, "BU5 twin 1 copy");
        CHECK(BU_DRAW(buv, malA, 0.0f, 1) == 0, "BU5 twin 2 rc");
        CHECK(nh_composite() == 0, "BU5 twin 2 composite");
        CHECK(nh_copy_pixels(bufr5c, (size_t)(W * H * 4)) == 0, "BU5 twin 2 copy");
        int bu5d = 0, bu5c = 0;
        for (size_t k = 0; k < sizeof(bufr5b); k++) { if (bufr2[k] != bufr5b[k]) bu5d++; }
        for (size_t k = 0; k < sizeof(bufr5c); k++) { if (bufr5b[k] != bufr5c[k]) bu5c++; }
        printf("[hdcheck] BU5 determinism framediff=%d vs-bu2 framediff=%d\n", bu5c, bu5d);
        CHECK(bu5c == 0, "BU5 twin renders byte-identical (determinism)");
        CHECK(bu5d == 0, "BU5 frame matches the BU2 frame (no state drift)");
        // BU6. REFUSAL LIFTED (Arc C part 17): base ON + PBR OFF now ROUTES
        // through the BINARY uv1 variant (rc 0 - the part-17 landing; the old
        // "PBR OFF refuses EVERY requester" rule is gone for BASE-ONLY requests).
        // Under the REDUCING carrier (UNLIT + white albedo + zero emission) BOTH
        // the PBR uv1 variant and the binary uv1 variant reduce to out = btex =
        // atlas-via-uv1 = BLUE EXACTLY (they SHARE the g_3d_uvbg bind group, so
        // the atlas sample is bit-identical; x * 1.0 and + 0.0 are IEEE-exact),
        // hence the PBR-OFF frame is BYTE-IDENTICAL to the PBR-ON frame - the
        // binary family carries the base-uv1 routing to PARITY with the PBR
        // family. The probe reads BLUE (the routing is consumed on the binary
        // lane too).
        static uint8_t bufr6a[W * H * 4], bufr6b[W * H * 4];
        CHECK(BU_DRAW(buv, malA, 0.0f, 1) == 0, "BU6 pre-draw rc");
        CHECK(nh_composite() == 0, "BU6 pre composite");
        CHECK(nh_copy_pixels(bufr6a, (size_t)(W * H * 4)) == 0, "BU6 pre copy");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BU6 PBR off rc");
        CHECK(BU_DRAW(buv, malA, 0.0f, 1) == 0, "BU6 PBR-off + base ON ROUTES (refusal lifted, rc 0)");
        CHECK(nh_composite() == 0, "BU6 composite");
        CHECK(nh_copy_pixels(bufr6b, (size_t)(W * H * 4)) == 0, "BU6 copy");
        int bu6d = 0;
        for (size_t k = 0; k < sizeof(bufr6a); k++) { if (bufr6a[k] != bufr6b[k]) bu6d++; }
        printf("[hdcheck] BU6 refusal-lifted parity framediff=%d\n", bu6d);
        CHECK(bu6d == 0, "BU6 PBR-off binary-uv1 frame == PBR-on frame (reducing-carrier parity)");
        CHECK(bufr6b[bu1_i + 0] == 255 && bufr6b[bu1_i + 1] == 0 && bufr6b[bu1_i + 2] == 0 && bufr6b[bu1_i + 3] == 255,
              "BU6 PBR-off + base ON -> BLUE texel via uv1 (binary-family routing consumed)");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "BU6 PBR on restore rc");
        // BU8. COMPOSED-VARIANT CARRY (the part-15 composition x part-16 base
        // routing integration): a TANGENT-bearing stream + a bound non-white
        // NRM selects the COMPOSED variant even for a base-only request (the
        // NRM-consumption-active branch of the routing rule); under UNLIT the
        // TBN block stays inert, so the frames reduce to the base lane's
        // oracles verbatim (base OFF -> WHITE; base ON -> BLUE via uv1; the
        // gate-failure twin -> WHITE byte-identical). The composed variant's
        // OWN UvcU buffer carries the fifth field (the dedicated-buffer
        // discipline, the R103 cross-lane-reuse lesson).
        static float buvT[4 * 15];
        memcpy(buvT, buv, sizeof(buv));
        for (int k = 0; k < 4; k++) {
            buvT[k * 15 + 8] = 1.0f;   // tan_x = 1 (the TBN block never runs under unlit)
            buvT[k * 15 + 11] = 1.0f;  // tan_w = 1 (the all_tan gate lane)
        }
        static uint8_t bunrm[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                bunrm[i] = 0; bunrm[i+1] = 0; bunrm[i+2] = 255; bunrm[i+3] = 255;
            }
        }
        CHECK(nh3d_set_slot_texture_3d(1, bunrm, 64, 64) == 0, "BU8 NRM bind rc (non-white sentinel)");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BU8 base OFF rc");
        static uint8_t bufr8a[W * H * 4], bufr8b[W * H * 4], bufr8c[W * H * 4];
        CHECK(BU_DRAW(buvT, malA, 0.0f, 1) == 0, "BU8 composed default draw rc");
        CHECK(nh_composite() == 0, "BU8 composed default composite");
        CHECK(nh_copy_pixels(bufr8a, (size_t)(W * H * 4)) == 0, "BU8 composed default copy");
        CHECK(bufr8a[bu1_i + 0] == 255 && bufr8a[bu1_i + 1] == 255 && bufr8a[bu1_i + 2] == 255 && bufr8a[bu1_i + 3] == 255,
              "BU8 composed base OFF -> WHITE");
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BU8 base ON rc");
        CHECK(BU_DRAW(buvT, malA, 0.0f, 1) == 0, "BU8 composed routed draw rc");
        CHECK(nh_composite() == 0, "BU8 composed routed composite");
        CHECK(nh_copy_pixels(bufr8b, (size_t)(W * H * 4)) == 0, "BU8 composed routed copy");
        CHECK(bufr8b[bu1_i + 0] == 255 && bufr8b[bu1_i + 1] == 0 && bufr8b[bu1_i + 2] == 0 && bufr8b[bu1_i + 3] == 255,
              "BU8 composed base ON -> BLUE texel via uv1 (the composed kernel routes)");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BU8 base OFF rc");
        CHECK(BU_DRAW(bun, malA, 0.0f, 1) == 0, "BU8 composed gate-twin draw rc");
        CHECK(nh_composite() == 0, "BU8 composed gate-twin composite");
        CHECK(nh_copy_pixels(bufr8c, (size_t)(W * H * 4)) == 0, "BU8 composed gate-twin copy");
        int bu8d = 0;
        for (size_t k = 0; k < sizeof(bufr8a); k++) { if (bufr8a[k] != bufr8c[k]) bu8d++; }
        printf("[hdcheck] BU8 composed gate-inert framediff=%d\n", bu8d);
        CHECK(bu8d == 0, "BU8 composed gate failure -> INERT factors-only (byte-identical)");
        CHECK(nh3d_clear_slot_texture_3d(1) == 0, "BU8 NRM clear rc");
        // BU7. error counter STILL at the section baseline + terminal hygiene.
        CHECK(nh3d_error_gen() == bugen0, "BU7 error counter unchanged across the whole section");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BU7 base route clear rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BU7 unlit off rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BU7 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BU7 emission restore rc");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BU7 PBR off rc");
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "BU7 atlas-sampler clear rc");
    }

    // SECTION BV (Arc C part 17): BINARY-FAMILY base-uv1 routing - the shader
    // arc's TOP post-R142 item closed ("Binary-family base-uv1 routing ... top
    // shader-arc item for full baseColor texCoord parity"). R142 routed
    // baseColorTexture.texCoord == 1 to uv1 on the TWO stride-60 PBR variants;
    // this section mirrors those semantics onto the BINARY family's DEFAULT
    // stage via the LAZY stride-60 binary uv1 variant (g_3d_pipe_binuv1 - the
    // R140/R141 lazy-variant pattern, NOT main-pipeline vertex-state surgery).
    // WITNESS CARRIER: UNLIT under PBR OFF with albedo WHITE + emission ZERO -
    // out = base + emv = (1,1,1) x btex + 0 = btex EXACTLY (the unlit early
    // return skips the shadow/ambient terms; x * 1.0 and + 0.0 are IEEE-exact).
    // SCENE: the BU on-axis quad (center origin, z=0, half-size 1.5, +Z normals,
    // CCW; camera E=(0,0,7); light malA; ambient 0) with uv0=(0.25,0.5) -> the
    // ATLAS's LEFT half (RED) and uv1=(0.75,0.5) -> its RIGHT half (BLUE).
    // ORACLES: base OFF -> the stride-60 stream SPLITS down (split-when-inert)
    // to the standard binary chain, which samples uv0 -> RED EXACTLY (the
    // UNCHANGED default - byte-identical to the pre-part-17 behavior); base ON +
    // gate pass -> the binary uv1 variant samples uv1 -> BLUE EXACTLY (the
    // routing consumed; RED != BLUE is the uv0-vs-uv1 discrimination); base ON +
    // gate FAIL (uv1-less twin) -> INERT-to-factors-only -> WHITE (NEVER a uv0
    // landing - the red half would show if the gate leaked); a SLOT request +
    // PBR OFF -> STILL REFUSED (rc 1, the R140 requested-but-failed discipline -
    // the slot select() routing lives in the PBR variants). BGRA read order:
    // [+0]=B [+1]=G [+2]=R [+3]=A.
    {
        int bgen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams (stride-60 + the uv1-less twin) ----
        static float bvv[4 * 15];
        static float bvn[4 * 15];
        static uint16_t bvidx[6];
        {
            static const float xs[4] = { -1.5f, 1.5f, 1.5f, -1.5f };
            static const float ys[4] = { -1.5f, -1.5f, 1.5f, 1.5f };
            for (int k = 0; k < 4; k++) {
                float *p = bvv + k * 15;
                p[0] = xs[k]; p[1] = ys[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = 0.25f; p[7] = 0.5f;                           // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.75f; p[13] = 0.5f;                         // uv1 -> BLUE half
                p[14] = 1.0f;                                        // presence flag
            }
            bvidx[0] = 0; bvidx[1] = 1; bvidx[2] = 2; bvidx[3] = 0; bvidx[4] = 2; bvidx[5] = 3;
        }
        memcpy(bvn, bvv, sizeof(bvv));
        for (int k = 0; k < 4; k++) bvn[k * 15 + 14] = 0.0f;   // uv1-less twin (gate fails)
        // ---- vp (the BU on-axis shape) ----
        static float bvP[16], bvV[16], bvp[16];
        perspective(bvP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(bvV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(bvp, bvP, bvV);
        // ---- carrier state: PBR OFF + UNLIT ON + albedo WHITE + emission ZERO
        // (out = btex EXACTLY); every routing flag CLEAR; base flag OFF (the
        // default - set explicitly for clarity).
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BV0 material (white albedo) rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BV0 emission zero rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "BV0 unlit ON (the witness carrier) rc");
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BV0 PBR OFF (the binary lane) rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BV0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BV0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BV0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BV0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "BV0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BV0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "BV0 EMI route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BV0 base route clear rc");
        // ---- the witness atlas: left RED / right BLUE (the BU carrier verbatim).
        // The upload replaces the atlas view WITHOUT a bind-group rebuild; the
        // sampler set below forces the recapture.
        static uint8_t bvka[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { bvka[i] = 255; bvka[i+1] = 0;   bvka[i+2] = 0; }
                else        { bvka[i] = 0;   bvka[i+1] = 0;   bvka[i+2] = 255; }
                bvka[i+3] = 255;
            }
        }
        CHECK(nh_upload_atlas(bvka, 64, 64) == 1, "BV0 atlas upload rc");
        // The rebuild trigger (the BU witness's ordering-safe shape): the neutral
        // CLAMP+LINEAR enums == today's fixed convention expressed as enums; the
        // set recaptures the NEW atlas view in every live group.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BV0 atlas-sampler rebuild trigger rc");
        #define BV_DRAW(stream, light3, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, bvidx, 6, bvp, (light3), (amb), (clear))
        int bv_i = (32 * W + 32) * 4;
        // BV1. DEFAULT frame (base OFF): the stride-60 stream SPLITS down
        // (split-when-inert) to the standard binary chain, which samples uv0 ->
        // the LEFT half RED EXACTLY (the UNCHANGED default - byte-identical to
        // the pre-part-17 behavior; the binary uv1 variant is never reached).
        static uint8_t bvfr1[W * H * 4];
        CHECK(BV_DRAW(bvv, malA, 0.0f, 1) == 0, "BV1 default draw rc");
        CHECK(nh_composite() == 0, "BV1 composite");
        CHECK(nh_copy_pixels(bvfr1, (size_t)(W * H * 4)) == 0, "BV1 copy");
        CHECK(bvfr1[bv_i + 0] == 0 && bvfr1[bv_i + 1] == 0 && bvfr1[bv_i + 2] == 255 && bvfr1[bv_i + 3] == 255,
              "BV1 base OFF -> RED texel via uv0 (the unchanged binary default)");
        // BV2. DISCRIMINATION (base ON + gate pass): the binary uv1 variant
        // samples the atlas through uv1 -> the RIGHT half BLUE EXACTLY; the
        // frame DIFFERS from the default frame (the routing is consumed). This
        // is the part-17 landing witnessed: the BINARY family now routes base
        // color to uv1 (RED != BLUE proves the base texture samples DIFFERENTLY
        // under the two UV sets on the binary lane).
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BV2 base route ON rc");
        static uint8_t bvfr2[W * H * 4];
        CHECK(BV_DRAW(bvv, malA, 0.0f, 1) == 0, "BV2 routed draw rc");
        CHECK(nh_composite() == 0, "BV2 composite");
        CHECK(nh_copy_pixels(bvfr2, (size_t)(W * H * 4)) == 0, "BV2 copy");
        CHECK(bvfr2[bv_i + 0] == 255 && bvfr2[bv_i + 1] == 0 && bvfr2[bv_i + 2] == 0 && bvfr2[bv_i + 3] == 255,
              "BV2 base ON -> BLUE texel via uv1 (binary-family routing consumed, exact)");
        int bv2d = 0;
        for (size_t k = 0; k < sizeof(bvfr1); k++) { if (bvfr1[k] != bvfr2[k]) bv2d++; }
        printf("[hdcheck] BV2 discrimination framediff=%d\n", bv2d);
        CHECK(bv2d > 0, "BV2 routed frame differs from the default frame (consumption)");
        // BV3. MESH-GATE INERT (the R142 parity): the uv1-less twin + base ON ->
        // the gate fails -> INERT-to-factors-only -> WHITE EXACTLY (NEVER a uv0
        // landing - the red half would show if the gate leaked onto uv0). The
        // frame DIFFERS from the routed frame (the gate is load-bearing).
        static uint8_t bvfr3[W * H * 4];
        CHECK(BV_DRAW(bvn, malA, 0.0f, 1) == 0, "BV3 gate-twin draw rc");
        CHECK(nh_composite() == 0, "BV3 composite");
        CHECK(nh_copy_pixels(bvfr3, (size_t)(W * H * 4)) == 0, "BV3 copy");
        CHECK(bvfr3[bv_i + 0] == 255 && bvfr3[bv_i + 1] == 255 && bvfr3[bv_i + 2] == 255 && bvfr3[bv_i + 3] == 255,
              "BV3 gate failure -> INERT factors-only -> WHITE (never a uv0 landing)");
        int bv3d = 0;
        for (size_t k = 0; k < sizeof(bvfr2); k++) { if (bvfr2[k] != bvfr3[k]) bv3d++; }
        printf("[hdcheck] BV3 gate-inert vs-routed framediff=%d\n", bv3d);
        CHECK(bv3d > 0, "BV3 gate-inert frame differs from the routed frame (the gate is load-bearing)");
        // BV4. SLOT-ROUTING REFUSAL STILL HOLDS: a slot request (MR uv1) + PBR
        // OFF -> rc 1 (the slot select() routing lives in the PBR variants; the
        // R140 requested-but-failed discipline verbatim - even though a base
        // signal could ride, an un-honorable slot request refuses the draw). The
        // post-refusal redraw equals the pre-refusal frame byte-identically (no
        // GPU work submitted).
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BV4 base OFF rc");
        static uint8_t bvfr4a[W * H * 4], bvfr4b[W * H * 4];
        CHECK(BV_DRAW(bvv, malA, 0.0f, 1) == 0, "BV4 pre-draw rc");
        CHECK(nh_composite() == 0, "BV4 pre composite");
        CHECK(nh_copy_pixels(bvfr4a, (size_t)(W * H * 4)) == 0, "BV4 pre copy");
        CHECK(nh3d_set_slot_uv1_3d(0, 1) == 0, "BV4 MR route ON rc");
        CHECK(BV_DRAW(bvv, malA, 0.0f, 1) == 1, "BV4 slot-route + PBR OFF REFUSED");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BV4 MR route clear rc");
        CHECK(BV_DRAW(bvv, malA, 0.0f, 1) == 0, "BV4 post-draw rc");
        CHECK(nh_composite() == 0, "BV4 composite");
        CHECK(nh_copy_pixels(bvfr4b, (size_t)(W * H * 4)) == 0, "BV4 copy");
        int bv4d = 0;
        for (size_t k = 0; k < sizeof(bvfr4a); k++) { if (bvfr4a[k] != bvfr4b[k]) bv4d++; }
        printf("[hdcheck] BV4 refusal no-mutation framediff=%d\n", bv4d);
        CHECK(bv4d == 0, "BV4 refusal left the render byte-identical (no mutation)");
        // BV5. RESTORE + DETERMINISM: base ON twice renders byte-identical AND
        // equal to BV2's frame (no state drift across the section - the BU5
        // shape).
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BV5 base route ON rc");
        static uint8_t bvfr5a[W * H * 4], bvfr5b[W * H * 4];
        CHECK(BV_DRAW(bvv, malA, 0.0f, 1) == 0, "BV5 twin 1 rc");
        CHECK(nh_composite() == 0, "BV5 twin 1 composite");
        CHECK(nh_copy_pixels(bvfr5a, (size_t)(W * H * 4)) == 0, "BV5 twin 1 copy");
        CHECK(BV_DRAW(bvv, malA, 0.0f, 1) == 0, "BV5 twin 2 rc");
        CHECK(nh_composite() == 0, "BV5 twin 2 composite");
        CHECK(nh_copy_pixels(bvfr5b, (size_t)(W * H * 4)) == 0, "BV5 twin 2 copy");
        int bv5d = 0, bv5c = 0;
        for (size_t k = 0; k < sizeof(bvfr5b); k++) { if (bvfr2[k] != bvfr5b[k]) bv5d++; }
        for (size_t k = 0; k < sizeof(bvfr5a); k++) { if (bvfr5a[k] != bvfr5b[k]) bv5c++; }
        printf("[hdcheck] BV5 determinism framediff=%d vs-bv2 framediff=%d\n", bv5c, bv5d);
        CHECK(bv5c == 0, "BV5 twin renders byte-identical (determinism)");
        CHECK(bv5d == 0, "BV5 frame matches the BV2 frame (no state drift)");
        // BV6. error counter STILL at the section baseline + terminal hygiene.
        CHECK(nh3d_error_gen() == bgen0, "BV6 error counter unchanged across the whole section");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BV6 base route clear rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BV6 unlit off rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BV6 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BV6 emission restore rc");
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "BV6 atlas-sampler clear rc");
    }

    // SECTION BW (Arc C part 18): REMAINING BINARY-STAGE uv1 COMPOSITIONS -
    // the shader arc's TIER-1 item post-R143 ("Remaining binary-stage uv1
    // compositions [alpha/PCF/cascade/MRT/USER + uv1]"). R143 routed base-uv1
    // on the binary family's DEFAULT stage; THIS section witnesses the two
    // LANDED compositions - the TRANSPARENT stage (fs_mesh_alpha: blend +
    // depth-write-off over the gated base sample) and the MRT stage (fs_mrt:
    // TWO color targets, target-0 albedo via the gated base sample, target-1
    // normal-debug INVARIANT) - each a lazy stride-60 variant sharing the
    // part-14 uv1 resources (site 15, zero new capture sites) - PLUS the
    // ROUTING-PRECEDENCE pins (the deferred-stage fall-through + the MRT-over-
    // alpha precedence). The PCF/cascade/USER compositions are DEFERRED with
    // their feasibility matrix in render3d_common.h's ARC-C-PART-18 section
    // (probe-verified mechanically feasible for PCF/cascade; labor-blocked on
    // dedicated layouts + new resize capture sites; USER contract-blocked).
    // WITNESS CARRIER (alpha): UNLIT under PBR OFF with albedo WHITE + emission
    // ZERO + mat-alpha 0.5 - out.rgb = btex, ea = 0.5 x btex.a = 0.5 EXACTLY
    // (dyadic); every asserted byte is an INTEGER result of the parity-safe
    // src-over composites over a flat opaque canvas (the MB2/M5 discipline:
    // coverage 0.5; source+dst channel sums EVEN - no .5 quantization boundary
    // anywhere). SCENE: the BV on-axis quad family (camera E=(0,0,7); light
    // malA; the fg quad at z=0, the CANVAS quad at z=-2 - farther, so the fg
    // passes the strict-Less test against the canvas's stored depth; uv0=
    // (0.25,0.5) -> the ATLAS's LEFT half (RED), uv1=(0.75,0.5) -> its RIGHT
    // half (BLUE)). BGRA read order: [+0]=B [+1]=G [+2]=R [+3]=A.
    {
        int bwgen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams: fg (z=0) + canvas (z=-2) + the uv1-less twin ----
        static float bwfg[4 * 15];
        static float bwcv[4 * 15];
        static float bwtw[4 * 15];
        static uint16_t bvidx2[6] = { 0, 1, 2, 0, 2, 3 };
        {
            static const float xs[4] = { -1.5f, 1.5f, 1.5f, -1.5f };
            static const float ys[4] = { -1.5f, -1.5f, 1.5f, 1.5f };
            for (int k = 0; k < 4; k++) {
                float *p = bwfg + k * 15;
                p[0] = xs[k]; p[1] = ys[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = 0.25f; p[7] = 0.5f;                           // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.75f; p[13] = 0.5f;                         // uv1 -> BLUE half
                p[14] = 1.0f;                                        // presence flag
            }
            memcpy(bwcv, bwfg, sizeof(bwfg));
            for (int k = 0; k < 4; k++) bwcv[k * 15 + 2] = -2.0f;  // canvas: FARTHER (z=-2)
            memcpy(bwtw, bwfg, sizeof(bwfg));
            for (int k = 0; k < 4; k++) bwtw[k * 15 + 14] = 0.0f;  // uv1-less twin (gate fails)
        }
        // ---- vp (the BV on-axis shape) ----
        static float bwP[16], bwV[16], bwp[16];
        perspective(bwP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(bwV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(bwp, bwP, bwV);
        // ---- BW0 state: PBR OFF + MRT OFF + every route CLEAR + alpha default.
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BW0 PBR OFF (the binary lane) rc");
        CHECK(nh3d_use_mrt_3d(0) == 0, "BW0 MRT OFF rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BW0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BW0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BW0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BW0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "BW0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BW0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "BW0 EMI route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BW0 base route clear rc");
        // The shadow volume resets to the J-section documented convention
        // (half 8 / near 8 / far 40 / eye 24 - the quad plane sits at view
        // distance 24, INSIDE the range, so its comparison reference stays
        // below the cleared 1.0) and the map to ALL-LIT (the invalidation
        // policy, light reset LAST so it clears whatever the setters touched).
        // Every later frame in this section then reads sh = 1.0 deterministically
        // (the alpha frames never sample it - the unlit early return - but the
        // MRT + precedence frames DO).
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BW0 shadow volume reset rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BW0 eye distance reset rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BW0 shadow all-lit reset rc");
        // ---- the witness atlas: left RED / right BLUE (the BV carrier verbatim).
        static uint8_t bwka[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { bwka[i] = 255; bwka[i+1] = 0;   bwka[i+2] = 0; }
                else        { bwka[i] = 0;   bwka[i+1] = 0;   bwka[i+2] = 255; }
                bwka[i+3] = 255;
            }
        }
        CHECK(nh_upload_atlas(bwka, 64, 64) == 1, "BW0 atlas upload rc");
        // The rebuild trigger (the BV witness's ordering-safe shape): the neutral
        // CLAMP+LINEAR enums == today's fixed convention expressed as enums; the
        // set recaptures the NEW atlas view in every live group.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BW0 atlas-sampler rebuild trigger rc");
        #define BW_DRAW(stream, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, bvidx2, 6, bwp, malA, (amb), (clear))
        // ---- ALPHA COMPOSITION ------------------------------------------------
        // Every frame is a FULL canvas+fg state pair (the MB2 discipline): the
        // canvas draws through the UNCHANGED opaque binary chain (alpha 1.0;
        // unlit BLACK albedo x texel + emission -> flat EXACT, texel-independent;
        // writes depth at z=-2), then the fg state (unlit WHITE albedo + ZERO
        // emission + alpha 0.5 -> ea = 0.5) draws over it (clear_first=0; the fg
        // at z=0 passes the strict-Less test against the canvas's stored depth).
        // BWA1. DISCRIMINATION-OFF: base OFF -> the stride-60 stream SPLITS down
        // (split-when-inert) to the standard chain, whose alpha selection rule
        // (0.5 < 1.0) routes through the STANDING transparent variant, which
        // samples uv0 -> RED; the src-over composite over the canvas (101,100,100)
        // is (178,50,50) EXACT (every sum even - no .5 boundary).
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "BWA1 canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(101.0f / 255.0f, 100.0f / 255.0f, 100.0f / 255.0f) == 0, "BWA1 canvas emission rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "BWA1 unlit ON (the carrier) rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BWA1 canvas alpha rc");
        CHECK(BW_DRAW(bwcv, 0.0f, 1) == 0, "BWA1 canvas draw rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BWA1 fg albedo rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BWA1 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "BWA1 fg alpha rc");
        static uint8_t bwfr1[W * H * 4];
        CHECK(BW_DRAW(bwfg, 0.0f, 0) == 0, "BWA1 fg draw rc");
        CHECK(nh_composite() == 0, "BWA1 composite");
        CHECK(nh_copy_pixels(bwfr1, (size_t)(W * H * 4)) == 0, "BWA1 copy");
        CHECK(UPXC(bwfr1, 32, 32, 2) == 178 && UPXC(bwfr1, 32, 32, 1) == 50 && UPXC(bwfr1, 32, 32, 0) == 50,
              "BWA1 base OFF -> uv0 RED blended over the canvas: (178,50,50) EXACT");
        // BWA2. DISCRIMINATION-ON (the part-18 landing witnessed): base ON ->
        // the ALPHA-uv1 composition samples uv1 -> BLUE; ea = 0.5; over the
        // parity-safe canvas (100,100,101) the composite is (50,50,178) EXACT.
        // The bytes DIFFER from BWA1 (the routing is consumed) AND from the raw
        // BLUE overwrite a binuv1 mis-route would produce (the blend proves the
        // transparent stage ran - the composition is load-bearing).
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "BWA2 canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 101.0f / 255.0f) == 0, "BWA2 canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BWA2 canvas alpha rc");
        CHECK(BW_DRAW(bwcv, 0.0f, 1) == 0, "BWA2 canvas draw rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BWA2 fg albedo rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BWA2 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "BWA2 fg alpha rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BWA2 base route ON rc");
        static uint8_t bwfr2[W * H * 4];
        CHECK(BW_DRAW(bwfg, 0.0f, 0) == 0, "BWA2 fg draw rc");
        CHECK(nh_composite() == 0, "BWA2 composite");
        CHECK(nh_copy_pixels(bwfr2, (size_t)(W * H * 4)) == 0, "BWA2 copy");
        CHECK(UPXC(bwfr2, 32, 32, 2) == 50 && UPXC(bwfr2, 32, 32, 1) == 50 && UPXC(bwfr2, 32, 32, 0) == 178,
              "BWA2 base ON -> uv1 BLUE blended via the ALPHA-uv1 composition: (50,50,178) EXACT");
        int bwa2d = 0;
        for (size_t k = 0; k < sizeof(bwfr1); k++) { if (bwfr1[k] != bwfr2[k]) bwa2d++; }
        printf("[hdcheck] BWA2 discrimination framediff=%d\n", bwa2d);
        CHECK(bwa2d > 0, "BWA2 routed frame differs from the default frame (consumption)");
        // BWA3. MESH-GATE INERT (the R142/R143 parity): the uv1-less twin +
        // base ON -> the gate fails -> INERT-to-factors-only -> the white-literal
        // btex -> ea = 0.5 over the parity-safe canvas (101,101,101) -> (178,178,178)
        // EXACT (NEVER a uv0 landing - the red-side bytes would show if the gate
        // leaked; NEVER the blue-side bytes of BWA2).
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "BWA3 canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(101.0f / 255.0f, 101.0f / 255.0f, 101.0f / 255.0f) == 0, "BWA3 canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BWA3 canvas alpha rc");
        CHECK(BW_DRAW(bwcv, 0.0f, 1) == 0, "BWA3 canvas draw rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BWA3 fg albedo rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BWA3 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "BWA3 fg alpha rc");
        static uint8_t bwfr3[W * H * 4];
        CHECK(BW_DRAW(bwtw, 0.0f, 0) == 0, "BWA3 gate-twin draw rc");
        CHECK(nh_composite() == 0, "BWA3 composite");
        CHECK(nh_copy_pixels(bwfr3, (size_t)(W * H * 4)) == 0, "BWA3 copy");
        CHECK(UPXC(bwfr3, 32, 32, 2) == 178 && UPXC(bwfr3, 32, 32, 1) == 178 && UPXC(bwfr3, 32, 32, 0) == 178,
              "BWA3 gate failure -> INERT factors-only -> white blend (178,178,178) EXACT (never a uv0 landing)");
        int bwa3d = 0;
        for (size_t k = 0; k < sizeof(bwfr2); k++) { if (bwfr2[k] != bwfr3[k]) bwa3d++; }
        printf("[hdcheck] BWA3 gate-inert vs-routed framediff=%d\n", bwa3d);
        CHECK(bwa3d > 0, "BWA3 gate-inert frame differs from the routed frame (the gate is load-bearing)");
        // BWA4. DETERMINISM: the BWA2 state re-rendered twice (each twin a FULL
        // canvas+fg pair - the canvas's clear_first=1 restarts the frame) byte-
        // identical AND equal to the BWA2 frame (no state drift across the
        // sub-section).
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "BWA4 canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 101.0f / 255.0f) == 0, "BWA4 canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BWA4 canvas alpha rc");
        static uint8_t bwfr4a[W * H * 4], bwfr4b[W * H * 4];
        CHECK(BW_DRAW(bwcv, 0.0f, 1) == 0, "BWA4 twin 1 canvas rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BWA4 twin 1 fg albedo rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BWA4 twin 1 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "BWA4 twin 1 fg alpha rc");
        CHECK(BW_DRAW(bwfg, 0.0f, 0) == 0, "BWA4 twin 1 fg rc");
        CHECK(nh_composite() == 0, "BWA4 twin 1 composite");
        CHECK(nh_copy_pixels(bwfr4a, (size_t)(W * H * 4)) == 0, "BWA4 twin 1 copy");
        CHECK(nh3d_set_material_3d(0.0f, 0.0f, 0.0f, 0.0f, 1.0f) == 0, "BWA4 twin 2 canvas albedo rc");
        CHECK(nh3d_set_material_emission_3d(100.0f / 255.0f, 100.0f / 255.0f, 101.0f / 255.0f) == 0, "BWA4 twin 2 canvas emission rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BWA4 twin 2 canvas alpha rc");
        CHECK(BW_DRAW(bwcv, 0.0f, 1) == 0, "BWA4 twin 2 canvas rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BWA4 twin 2 fg albedo rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BWA4 twin 2 fg emission rc");
        CHECK(nh3d_set_material_alpha_3d(0.5f) == 0, "BWA4 twin 2 fg alpha rc");
        CHECK(BW_DRAW(bwfg, 0.0f, 0) == 0, "BWA4 twin 2 fg rc");
        CHECK(nh_composite() == 0, "BWA4 twin 2 composite");
        CHECK(nh_copy_pixels(bwfr4b, (size_t)(W * H * 4)) == 0, "BWA4 twin 2 copy");
        int bwa4c = 0, bwa4d = 0;
        for (size_t k = 0; k < sizeof(bwfr4b); k++) { if (bwfr2[k] != bwfr4b[k]) bwa4d++; }
        for (size_t k = 0; k < sizeof(bwfr4a); k++) { if (bwfr4a[k] != bwfr4b[k]) bwa4c++; }
        printf("[hdcheck] BWA4 determinism framediff=%d vs-bwa2 framediff=%d\n", bwa4c, bwa4d);
        CHECK(bwa4c == 0, "BWA4 twin renders byte-identical (determinism)");
        CHECK(bwa4d == 0, "BWA4 frame matches the BWA2 frame (no state drift)");
        // ---- ROUTING-PRECEDENCE PINS ------------------------------------------
        // BWA5. PCF-PRECEDENCE OVER ALPHA (the Arc C part 19 LIFT): PCF ON +
        // base ON + alpha 0.5 -> the PCF-uv1 composition WINS over alpha (the
        // main chain's precedence: MRT > USER > cascade > PCF > alpha): the
        // frame is the RAW BLUE overwrite (0,0,255) EXACTLY - NO blend (the
        // alpha-uv1 composition would give (1,1,129) over the engine clear at
        // coverage 0.5) AND uv1-consumed (a uv0 landing would give the red
        // side). The oracle point REDUCES the PCF stage to btex (ambient 0 +
        // the all-lit map + lam 1.0 on the +Z normals -> sh = 1.0 EXACTLY), so
        // the BYTES coincide with the R144 fall-through they replace; the
        // SECTION BPX witnesses carry the shadow-discrimination teeth (the
        // penumbra pixel DIFFERS from the binary fall-through where the tap
        // average is intermediate and the single tap is extreme).
        CHECK(nh3d_shadow_set_pcf_3d(1, 2.0f) == 0, "BWA5 PCF knob ON rc");
        static uint8_t bwfr5[W * H * 4];
        CHECK(BW_DRAW(bwfg, 0.0f, 1) == 0, "BWA5 fall-through draw rc");
        CHECK(nh_composite() == 0, "BWA5 composite");
        CHECK(nh_copy_pixels(bwfr5, (size_t)(W * H * 4)) == 0, "BWA5 copy");
        CHECK(UPXC(bwfr5, 32, 32, 0) == 255 && UPXC(bwfr5, 32, 32, 1) == 0 && UPXC(bwfr5, 32, 32, 2) == 0,
              "BWA5 PCF ON -> pcf-uv1 composition wins over alpha: RAW BLUE (0,0,255) EXACT (no blend; the oracle point reduces the PCF stage to btex)");
        CHECK(nh3d_shadow_set_pcf_3d(0, 2.0f) == 0, "BWA5 PCF knob OFF rc");
        // BWA6. MRT-OVER-ALPHA PRECEDENCE (the main chain's top knob): MRT ON +
        // alpha 0.5 + base ON -> the MRT-uv1 composition wins (the alpha
        // selection rule never runs): target 0 = btex(uv1) at ambient 0 over the
        // all-lit map = BLUE (0,0,255) EXACTLY (lam = 1.0 on the +Z normals; the
        // alpha-uv1 composition would give the blended (1,1,129) instead).
        CHECK(nh3d_use_mrt_3d(1) == 0, "BWA6 MRT ON rc");
        static uint8_t bwfr6[W * H * 4];
        CHECK(BW_DRAW(bwfg, 0.0f, 1) == 0, "BWA6 mrt-uv1 draw rc");
        CHECK(nh_composite() == 0, "BWA6 composite");
        CHECK(nh_copy_pixels(bwfr6, (size_t)(W * H * 4)) == 0, "BWA6 copy");
        CHECK(UPXC(bwfr6, 32, 32, 0) == 255 && UPXC(bwfr6, 32, 32, 1) == 0 && UPXC(bwfr6, 32, 32, 2) == 0,
              "BWA6 MRT ON -> mrt-uv1 wins over alpha: target 0 = BLUE (0,0,255) EXACT (precedence pinned)");
        CHECK(nh3d_use_mrt_3d(0) == 0, "BWA6 MRT OFF rc");
        // ---- MRT COMPOSITION ---------------------------------------------------
        // BWM1. DISCRIMINATION-ON (the MRT composition): base ON at ambient 1.0
        // over the all-lit map -> target 0 = uv1 texel EXACTLY (the lam term
        // rides (1-ambient) = 0.0); target 1 (the normal-debug aux) = the raw
        // normal (0,0,1) -> BGRA (255,0,0,255).
        CHECK(nh3d_use_mrt_3d(1) == 0, "BWM1 MRT enable rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BWM1 alpha default rc");
        static uint8_t bwfrm1[W * H * 4];
        static uint8_t bwaux1[W * H * 4];
        CHECK(BW_DRAW(bwfg, 1.0f, 1) == 0, "BWM1 mrt-uv1 draw rc");
        CHECK(nh_composite() == 0, "BWM1 composite");
        CHECK(nh_copy_pixels(bwfrm1, (size_t)(W * H * 4)) == 0, "BWM1 copy");
        int naux1 = nh3d_mrt_readback_3d(bwaux1, (uint64_t)(W * H * 4));
        CHECK(naux1 == W * H * 4, "BWM1 aux readback count");
        CHECK(UPXC(bwfrm1, 32, 32, 0) == 255 && UPXC(bwfrm1, 32, 32, 1) == 0 && UPXC(bwfrm1, 32, 32, 2) == 0,
              "BWM1 base ON -> target 0 = uv1 BLUE EXACTLY (the MRT composition consumed)");
        CHECK(UPXC(bwaux1, 32, 32, 0) == 255 && UPXC(bwaux1, 32, 32, 1) == 0 && UPXC(bwaux1, 32, 32, 2) == 0 && UPXC(bwaux1, 32, 32, 3) == 255,
              "BWM1 target 1 = the raw normal (0,0,1) EXACTLY");
        // BWM2. GATE-INERTNESS + AUX-INVARIANCE: the uv1-less TWIN + base ON ->
        // the gate fails -> INERT-to-factors-only -> the white-literal btex ->
        // target 0 = white EXACTLY (NEVER a uv0 landing - the red-side bytes
        // would show if the gate leaked; NEVER the blue-side bytes of BWM1);
        // target 1 BYTE-IDENTICAL to BWM1's (the routing touches ONLY target 0's
        // base sample - the aux composes undisturbed). NOTE: base OFF would NOT
        // witness inertness here - no routing request means the split-when-inert
        // path takes the draw to the STANDING stride-32 chain (uv0 sampling),
        // the R143 semantics verbatim; the gate-failure twin is the inert path.
        static uint8_t bwfrm2[W * H * 4];
        static uint8_t bwaux2[W * H * 4];
        CHECK(BW_DRAW(bwtw, 1.0f, 1) == 0, "BWM2 gate-twin draw rc");
        CHECK(nh_composite() == 0, "BWM2 composite");
        CHECK(nh_copy_pixels(bwfrm2, (size_t)(W * H * 4)) == 0, "BWM2 copy");
        int naux2 = nh3d_mrt_readback_3d(bwaux2, (uint64_t)(W * H * 4));
        CHECK(naux2 == W * H * 4, "BWM2 aux readback count");
        CHECK(UPXC(bwfrm2, 32, 32, 0) == 255 && UPXC(bwfrm2, 32, 32, 1) == 255 && UPXC(bwfrm2, 32, 32, 2) == 255,
              "BWM2 gate failure -> target 0 = INERT white EXACTLY (never a uv0 landing)");
        int bwmd = 0;
        for (size_t k = 0; k < sizeof(bwaux1); k++) { if (bwaux1[k] != bwaux2[k]) bwmd++; }
        printf("[hdcheck] BWM2 aux-invariance framediff=%d\n", bwmd);
        CHECK(bwmd == 0, "BWM2 target 1 byte-identical across the gate state (aux invariance)");
        int bwmtd = 0;
        for (size_t k = 0; k < sizeof(bwfrm1); k++) { if (bwfrm1[k] != bwfrm2[k]) bwmtd++; }
        printf("[hdcheck] BWM2 c0 discrimination framediff=%d\n", bwmtd);
        CHECK(bwmtd > 0, "BWM2 target 0 differs across the gate state (consumption)");
        // BWM3. TERMINAL HYGIENE: MRT OFF + the route/state restored + the error
        // counter STILL at the section baseline (the whole section fired ZERO
        // Path-A errors).
        CHECK(nh3d_use_mrt_3d(0) == 0, "BWM3 MRT disable rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BWM3 base route clear rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BWM3 unlit off rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BWM3 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BWM3 emission restore rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BWM3 alpha restore rc");
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "BWM3 atlas-sampler clear rc");
        CHECK(nh3d_error_gen() == bwgen0, "BWM3 error counter unchanged across the whole section");
    }
    // SECTION BPX (Arc C part 19): PCF+uv1 COMPOSITION - the shader arc's
    // TIER-1 item post-R144 ("PCF+uv1 composition - probe-verified mechanically
    // feasible; blocked by dedicated layout + new resize capture sites"). R144
    // landed ALPHA+uv1 and MRT+uv1 (zero-new-capture-site); THIS part lands the
    // PCF composition via the DEDICATED 8-entry layout (the PCF variant's 7
    // bindings + UvcU@7) + its OWN bind group/PCFP uniform + the stride-60
    // vertex state sharing the part-14 uv1 resources - and the NEW resize
    // capture site across the three rebuild paths (scene-resize nb[] site 17 +
    // the slot-rebuild eighth pointer + the atlas-sampler-rebuild thirteenth
    // entry). WITNESS CARRIER: the BW quad family (camera E=(0,0,7); light
    // malA=(0,0,1) - lam = 1.0 EXACT on the +Z normals; uv0=(0.4,0.4) -> the
    // ATLAS's LEFT half (RED), uv1=(0.6,0.6) -> its RIGHT half (BLUE)). THE
    // DISCRIMINATION requires a RENDERED shadow map (a uniform map gives BOTH
    // stages sh=1.0 or sh=0.0 identically - the tap average differs from the
    // single tap ONLY where the kernel straddles an edge): a CASTER quad
    // (center (0.3,0,0.5), half 0.3) renders into the shadow map ALONE; with
    // light L=(0,0,1) the shadow falls straight down (-Z, no xy displacement)
    // spanning world x in [0, 0.6] on the receiver plane z=0 - its EDGE crosses
    // the screen center (world x=0), so the r=2 kernel's 5-texel window
    // straddling the edge yields STRICTLY INTERMEDIATE factors (k/5, k in
    // {1..4}) where the binary single tap is EXTREME (0 or 1). The oracle
    // arithmetic: c = btex * (0 + 1*lam) * sh = btex * sh (ambient 0); the BLUE
    // texel's B channel carries sh (round(255*sh): deep-lit 255, deep-shadow 0,
    // penumbra 51/102/153/204). BGRA read order: [+0]=B [+1]=G [+2]=R [+3]=A.
    {
        int bpxgen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams: the receiver quad (stride-60) + its uv1-less
        // gate-failure twin + the caster quad (stride-32, shadow lane) ----
        static float bpxrcv[4 * 15];
        static float bxtw[4 * 15];
        static float bpxcst[4 * 8];
        static uint16_t bpxidx[6] = { 0, 1, 2, 0, 2, 3 };
        {
            static const float rx[4] = { -2.0f, 2.0f, 2.0f, -2.0f };
            static const float ry[4] = { -2.0f, -2.0f, 2.0f, 2.0f };
            for (int k = 0; k < 4; k++) {
                float *p = bpxrcv + k * 15;
                p[0] = rx[k]; p[1] = ry[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;          // nrm +Z
                p[6] = 0.4f; p[7] = 0.4f;                        // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.6f; p[13] = 0.6f;                      // uv1 -> BLUE half
                p[14] = 1.0f;                                    // presence flag
            }
            memcpy(bxtw, bpxrcv, sizeof(bpxrcv));
            for (int k = 0; k < 4; k++) bxtw[k * 15 + 14] = 0.0f; // gate-failure twin
            // The caster: center (0.3, 0, 0.5), half 0.3, z=0.5 (BETWEEN the
            // light and the receiver plane); stride-32 (pos3 nrm3 uv2).
            static const float cx[4] = { 0.0f, 0.6f, 0.6f, 0.0f };
            static const float cy[4] = { -0.3f, -0.3f, 0.3f, 0.3f };
            static const float cuv[4][2] = { { 0.0f, 0.0f }, { 1.0f, 0.0f }, { 1.0f, 1.0f }, { 0.0f, 1.0f } };
            for (int k = 0; k < 4; k++) {
                float *p = bpxcst + k * 8;
                p[0] = cx[k]; p[1] = cy[k]; p[2] = 0.5f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = cuv[k][0]; p[7] = cuv[k][1];
            }
        }
        // ---- vp (the BW on-axis shape) ----
        static float bpxP[16], bpxV[16], bpxp[16];
        perspective(bpxP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(bpxV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(bpxp, bpxP, bpxV);
        // ---- BPX0 state: PBR OFF + MRT OFF + every route CLEAR + defaults ----
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BPX0 PBR OFF (the binary lane) rc");
        CHECK(nh3d_use_mrt_3d(0) == 0, "BPX0 MRT OFF rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BPX0 unlit OFF rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BPX0 albedo WHITE rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BPX0 emission ZERO rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BPX0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BPX0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BPX0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BPX0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "BPX0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BPX0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "BPX0 EMI route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BPX0 base route clear rc");
        // The shadow volume resets to the J-section documented convention
        // (half 8 / near 8 / far 40 / eye 24) and the map to ALL-LIT (light
        // reset LAST so it clears whatever the setters touched).
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BPX0 shadow volume reset rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BPX0 eye distance reset rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BPX0 shadow all-lit reset rc");
        // ---- the witness atlas: left RED / right BLUE (the BW carrier verbatim).
        static uint8_t bpxka[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { bpxka[i] = 255; bpxka[i+1] = 0;   bpxka[i+2] = 0; }
                else        { bpxka[i] = 0;   bpxka[i+1] = 0;   bpxka[i+2] = 255; }
                bpxka[i+3] = 255;
            }
        }
        CHECK(nh_upload_atlas(bpxka, 64, 64) == 1, "BPX0 atlas upload rc");
        // The rebuild trigger (the BW witness's ordering-safe shape): the neutral
        // CLAMP+LINEAR enums == today's fixed convention expressed as enums; the
        // set recaptures the NEW atlas view in every live group.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BPX0 atlas-sampler rebuild trigger rc");
        // ---- the shadow map: render the CASTER ALONE (the receiver never
        // casts - it is drawn to the scene target AFTER this pass). ----
        static const uint64_t bpxvo[1] = { 0u };
        static const uint64_t bpxvn[1] = { 4u };
        static const uint64_t bpxio[1] = { 0u };
        static const uint64_t bpxin[1] = { 6u };
        CHECK(nh3d_shadow_render_3d(bpxcst, 4, bpxidx, 6, bpxvo, bpxvn, bpxio, bpxin, 1, 1) == 0,
              "BPX caster shadow render rc");
        #define BPX_DRAW(stream, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, bpxidx, 6, bpxp, malA, (amb), (clear))
        // ---- BPX1. DISCRIMINATION UNDER RENDERED SHADOWING ----
        // F1: PCF ON (r=2) + base ON -> the PCF-uv1 composition (the gated
        // uv1 sample modulated by the 5-tap box average). F2: PCF OFF + base
        // ON + alpha 1.0 -> the binuv1 fall-through (the SAME gated sample, the
        // SINGLE-tap binary factor). The frames DIFFER exactly where the r=2
        // kernel straddles the shadow edge (the tap average strictly
        // intermediate, the single tap extreme); everywhere else they CONVERGE
        // (deep-lit/deep-shadow extremes - the R103 N3 pattern over the uv1
        // lane). At every differing pixel: F2's B channel is EXTREME (0 or
        // 255), F1's is STRICTLY INTERMEDIATE (0 < v < 255), and the hue
        // channels are IDENTICAL (both zero on the BLUE texel - a uv0 mis-route
        // would flip the R/G pattern).
        CHECK(nh3d_shadow_set_pcf_3d(1, 2.0f) == 0, "BPX1 PCF ON r=2 rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BPX1 base route ON rc");
        static uint8_t bxf1[W * H * 4];
        static uint8_t bxf2[W * H * 4];
        CHECK(BPX_DRAW(bpxrcv, 0.0f, 1) == 0, "BPX1 pcf-uv1 draw rc");
        CHECK(nh_composite() == 0, "BPX1 composite");
        CHECK(nh_copy_pixels(bxf1, (size_t)(W * H * 4)) == 0, "BPX1 copy");
        CHECK(nh3d_shadow_set_pcf_3d(0, 2.0f) == 0, "BPX1 PCF OFF rc");
        CHECK(BPX_DRAW(bpxrcv, 0.0f, 1) == 0, "BPX1 binuv1 draw rc");
        CHECK(nh_composite() == 0, "BPX1 composite 2");
        CHECK(nh_copy_pixels(bxf2, (size_t)(W * H * 4)) == 0, "BPX1 copy 2");
        int bxdiff = 0, bxmid = 0, bxext = 0, bxhue = 0;
        for (int y = 0; y < H; y++) {
            for (int x = 0; x < W; x++) {
                size_t i = ((size_t)y * W + (size_t)x) * 4;
                if (bxf1[i] != bxf2[i] || bxf1[i+1] != bxf2[i+1] || bxf1[i+2] != bxf2[i+2]) {
                    bxdiff++;
                    // B channel: F2 extreme, F1 strictly intermediate.
                    if ((bxf2[i] == 0 || bxf2[i] == 255) && bxf1[i] > 0 && bxf1[i] < 255) bxmid++;
                    if (bxf2[i] == 0 || bxf2[i] == 255) bxext++;
                    // Hue channels identical (both zero on the BLUE texel).
                    if (bxf1[i+1] == bxf2[i+1] && bxf1[i+2] == bxf2[i+2]) bxhue++;
                }
            }
        }
        printf("[hdcheck] BPX1 discrimination diff=%d mid=%d ext=%d hue=%d\n", bxdiff, bxmid, bxext, bxhue);
        CHECK(bxdiff > 0, "BPX1 the penumbra band exists (pcf != binuv1 under rendered shadowing)");
        CHECK(bxmid == bxdiff, "BPX1 EVERY differing pixel: F2 B-channel EXTREME + F1 B-channel STRICTLY INTERMEDIATE (the tap average is the discriminator)");
        CHECK(bxext == bxdiff, "BPX1 EVERY differing pixel: F2 B-channel in {0,255} (the single tap is extreme)");
        CHECK(bxhue == bxdiff, "BPX1 EVERY differing pixel: hue channels identical (no uv0 mis-route)");
        // The convergence face (the R103 N3 pattern): deep-extreme pixels are
        // IDENTICAL across the two stages - count the converged extreme pixels
        // (the quad's deep-lit/deep-shadow regions away from the edge).
        int bxconv = 0;
        for (int y = 0; y < H; y++) {
            for (int x = 0; x < W; x++) {
                size_t i = ((size_t)y * W + (size_t)x) * 4;
                if (bxf1[i] == bxf2[i] && (bxf1[i] == 0 || bxf1[i] == 255) && bxf1[i+2] == 0 && bxf1[i+1] == 0) bxconv++;
            }
        }
        printf("[hdcheck] BPX1 converged-extreme pixels=%d\n", bxconv);
        CHECK(bxconv > 0, "BPX1 deep-extreme pixels CONVERGE across the two stages (the R103 N3 pattern)");
        // ---- BPX2. MESH-GATE INERTNESS through the PCF stage: the uv1-less
        // twin + base ON -> the gate fails -> INERT-to-factors-only -> the
        // white-literal btex -> out = white * lam * sh over the ALL-LIT map =
        // WHITE (255,255,255) EXACTLY (NEVER a uv0 landing - the red-side
        // bytes would show if the gate leaked; NEVER the blue-side bytes of
        // BPX1's F1). The shadow map resets to ALL-LIT first (light LAST).
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BPX2 shadow volume reset rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BPX2 eye distance reset rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BPX2 shadow all-lit reset rc");
        CHECK(nh3d_shadow_set_pcf_3d(1, 2.0f) == 0, "BPX2 PCF ON r=2 rc");
        static uint8_t bxf3[W * H * 4];
        CHECK(BPX_DRAW(bxtw, 0.0f, 1) == 0, "BPX2 gate-twin draw rc");
        CHECK(nh_composite() == 0, "BPX2 composite");
        CHECK(nh_copy_pixels(bxf3, (size_t)(W * H * 4)) == 0, "BPX2 copy");
        CHECK(UPXC(bxf3, 32, 32, 0) == 255 && UPXC(bxf3, 32, 32, 1) == 255 && UPXC(bxf3, 32, 32, 2) == 255,
              "BPX2 gate failure -> INERT factors-only -> white EXACT (never a uv0 landing)");
        int bxd2 = 0;
        for (size_t k = 0; k < sizeof(bxf1); k++) { if (bxf1[k] != bxf3[k]) bxd2++; }
        printf("[hdcheck] BPX2 gate-inert vs-F1 framediff=%d\n", bxd2);
        CHECK(bxd2 > 0, "BPX2 gate-inert frame differs from the routed frame (the gate is load-bearing)");
        // ---- BPX3. DETERMINISM: the BPX1 F1 state re-rendered twice (each a
        // FULL clear_first restart) byte-identical AND equal to F1 (no state
        // drift across the sub-section). The caster map must be re-rendered
        // (BPX2's all-lit reset cleared it).
        CHECK(nh3d_shadow_render_3d(bpxcst, 4, bpxidx, 6, bpxvo, bpxvn, bpxio, bpxin, 1, 1) == 0,
              "BPX3 caster re-render rc");
        static uint8_t bxf4a[W * H * 4], bxf4b[W * H * 4];
        CHECK(BPX_DRAW(bpxrcv, 0.0f, 1) == 0, "BPX3 twin 1 draw rc");
        CHECK(nh_composite() == 0, "BPX3 twin 1 composite");
        CHECK(nh_copy_pixels(bxf4a, (size_t)(W * H * 4)) == 0, "BPX3 twin 1 copy");
        CHECK(BPX_DRAW(bpxrcv, 0.0f, 1) == 0, "BPX3 twin 2 draw rc");
        CHECK(nh_composite() == 0, "BPX3 twin 2 composite");
        CHECK(nh_copy_pixels(bxf4b, (size_t)(W * H * 4)) == 0, "BPX3 twin 2 copy");
        int bxd3 = 0, bxd4 = 0;
        for (size_t k = 0; k < sizeof(bxf4b); k++) { if (bxf4a[k] != bxf4b[k]) bxd3++; }
        for (size_t k = 0; k < sizeof(bxf4a); k++) { if (bxf1[k] != bxf4a[k]) bxd4++; }
        printf("[hdcheck] BPX3 determinism framediff=%d vs-F1 framediff=%d\n", bxd3, bxd4);
        CHECK(bxd3 == 0, "BPX3 twin renders byte-identical (determinism)");
        CHECK(bxd4 == 0, "BPX3 frame matches the BPX1 F1 frame (no state drift)");
        // ---- BPX4. RESIZE-CAPTURE PARTICIPATION (the part-19 crux): the
        // DEDICATED bind group joins the scene-resize rebuild list as site 17
        // (and the slot/atlas-sampler paths as the eighth/thirteenth entries).
        // A resize WHILE the variant is live must rebuild it against the NEW
        // shadow view: resize to 256 (the PCFP texel field tracks the
        // resolution live - 1/256), re-render the caster, redraw -> the frame
        // DIFFERS from F1 (the widened world-space penumbra band proves the
        // rebuilt group + the live texel upload compose); then resize BACK to
        // 512, re-render, redraw -> BYTE-IDENTICAL to F1 (the full round-trip
        // through TWO resize rebuilds of the dedicated group - a stale capture
        // would sample the destroyed old view: a validation error at draw time
        // (counter dirty) or wrong-map pixels).
        CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "BPX4 resize to 256 rc");
        CHECK(nh3d_shadow_render_3d(bpxcst, 4, bpxidx, 6, bpxvo, bpxvn, bpxio, bpxin, 1, 1) == 0,
              "BPX4 caster re-render at 256 rc");
        static uint8_t bxf5[W * H * 4];
        CHECK(BPX_DRAW(bpxrcv, 0.0f, 1) == 0, "BPX4 256 draw rc");
        CHECK(nh_composite() == 0, "BPX4 composite");
        CHECK(nh_copy_pixels(bxf5, (size_t)(W * H * 4)) == 0, "BPX4 copy");
        int bxd5 = 0;
        for (size_t k = 0; k < sizeof(bxf5); k++) { if (bxf1[k] != bxf5[k]) bxd5++; }
        printf("[hdcheck] BPX4 256-resize vs-F1 framediff=%d\n", bxd5);
        CHECK(bxd5 > 0, "BPX4 the 256-resize frame differs (the widened kernel + rebuilt group compose)");
        CHECK(nh3d_error_gen() == bpxgen0, "BPX4 error counter clean after the 256 resize rebuild");
        CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "BPX4 resize back to 512 rc");
        CHECK(nh3d_shadow_render_3d(bpxcst, 4, bpxidx, 6, bpxvo, bpxvn, bpxio, bpxin, 1, 1) == 0,
              "BPX4 caster re-render at 512 rc");
        static uint8_t bxf6[W * H * 4];
        CHECK(BPX_DRAW(bpxrcv, 0.0f, 1) == 0, "BPX4 512 draw rc");
        CHECK(nh_composite() == 0, "BPX4 composite 2");
        CHECK(nh_copy_pixels(bxf6, (size_t)(W * H * 4)) == 0, "BPX4 copy 2");
        int bxd6 = 0;
        for (size_t k = 0; k < sizeof(bxf6); k++) { if (bxf1[k] != bxf6[k]) bxd6++; }
        printf("[hdcheck] BPX4 512-roundtrip vs-F1 framediff=%d\n", bxd6);
        CHECK(bxd6 == 0, "BPX4 the 512 round-trip frame is BYTE-IDENTICAL to F1 (the dedicated group survived TWO resize rebuilds)");
        CHECK(nh3d_error_gen() == bpxgen0, "BPX4 error counter clean after the 512 resize rebuild");
        // ---- BPX5. TERMINAL HYGIENE: PCF OFF + the route/state restored +
        // the shadow map back to ALL-LIT + the resolution at the default +
        // the error counter STILL at the section baseline (the whole section
        // fired ZERO Path-A errors).
        CHECK(nh3d_shadow_set_pcf_3d(0, 2.0f) == 0, "BPX5 PCF OFF rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BPX5 base route clear rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BPX5 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BPX5 emission restore rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BPX5 alpha restore rc");
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "BPX5 atlas-sampler clear rc");
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BPX5 shadow volume restore rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BPX5 eye distance restore rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BPX5 shadow all-lit restore rc");
        CHECK(nh3d_error_gen() == bpxgen0, "BPX5 error counter unchanged across the whole section");
    }
    // SECTION BCA (Arc C part 20): CASCADE+uv1 COMPOSITION - the shader arc's
    // TIER-1 item post-R145 ("CASCADE+uv1 [heaviest] - probe-verified
    // mechanically feasible (R144 matrix (d)); the dedicated bind group
    // captures BOTH slot-0 cascade views -> the new capture site mirrors the
    // cascade rebind shape across resize sites 11/12 family; the part-19 PCF
    // landing is the proven re-entry path extended to the cascade rebind").
    // R145 landed PCF+uv1 via the dedicated 8-entry layout; THIS section
    // witnesses the CASCADE composition via the DEDICATED 9-entry layout (the
    // cascade variant's 8 bindings - TWO depth textures + CascU - + UvcU@8) +
    // its OWN bind group/CascU uniform + the NEW dual-cascade-view resize
    // capture site (scene-resize nb[] site 18 - the sites 11/12 rebind shape,
    // each view passed EXPLICITLY from the freshly recreated set - + the
    // slot-rebuild ninth pointer + the atlas-sampler-rebuild fourteenth entry).
    // WITNESS CARRIER: the BPX quad family (camera E=(0,0,7); light malA=(0,0,1)
    // - lam = 1.0 EXACT on the +Z normals; uv0=(0.4,0.4) -> the ATLAS's LEFT
    // half (RED), uv1=(0.6,0.6) -> its RIGHT half (BLUE)). THE DISCRIMINATION
    // requires a RENDERED cascade map: a CASTER quad (center (0.3,0,0.5), half
    // 0.3) renders into the CASCADE maps ALONE (the binary map stays ALL-LIT -
    // the F2 control); with light L=(0,0,1) the shadow falls straight down
    // spanning world x in [0, 0.6] on the receiver plane z=0. The receiver sits
    // at view distance 24 (the documented volume convention: eye 24 / near 8 /
    // far 40) -> RANGE 1's hard select (the split at blend 0.5: mid ~ 20.94,
    // band ~ 0.65; span1 starts ~ 20.30). The cascade stage's per-range
    // comparison is SINGLE-TAP (unlike the PCF stage's box average), so F1
    // (cascade ON + base ON -> the CASCADE-uv1 composition) and F2 (cascade
    // OFF + base ON -> the binuv1 fall-through over the all-lit binary map)
    // differ EXACTLY at the recorded shadow footprint: F1's B channel 0
    // (deep-shadow) where F2's is 255 (all-lit) - NO penumbra class. The oracle
    // arithmetic: c = btex * (0 + 1*lam) * sh = btex * sh (ambient 0); the BLUE
    // texel's B channel carries sh (round(255*sh): deep-lit 255, deep-shadow
    // 0). BGRA read order: [+0]=B [+1]=G [+2]=R [+3]=A.
    {
        int bcagen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams: the receiver quad (stride-60) + its uv1-less
        // gate-failure twin + the caster quad (stride-32, cascade lane) ----
        static float bcrecv[4 * 15];
        static float bctw[4 * 15];
        static float bccst[4 * 8];
        static uint16_t bcidx[6] = { 0, 1, 2, 0, 2, 3 };
        {
            static const float rx[4] = { -2.0f, 2.0f, 2.0f, -2.0f };
            static const float ry[4] = { -2.0f, -2.0f, 2.0f, 2.0f };
            for (int k = 0; k < 4; k++) {
                float *p = bcrecv + k * 15;
                p[0] = rx[k]; p[1] = ry[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;          // nrm +Z
                p[6] = 0.4f; p[7] = 0.4f;                        // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.6f; p[13] = 0.6f;                      // uv1 -> BLUE half
                p[14] = 1.0f;                                    // presence flag
            }
            memcpy(bctw, bcrecv, sizeof(bcrecv));
            for (int k = 0; k < 4; k++) bctw[k * 15 + 14] = 0.0f; // gate-failure twin
            // The caster: center (0.3, 0, 0.5), half 0.3, z=0.5 (BETWEEN the
            // light and the receiver plane); stride-32 (pos3 nrm3 uv2).
            static const float cx[4] = { 0.0f, 0.6f, 0.6f, 0.0f };
            static const float cy[4] = { -0.3f, -0.3f, 0.3f, 0.3f };
            static const float cuv[4][2] = { { 0.0f, 0.0f }, { 1.0f, 0.0f }, { 1.0f, 1.0f }, { 0.0f, 1.0f } };
            for (int k = 0; k < 4; k++) {
                float *p = bccst + k * 8;
                p[0] = cx[k]; p[1] = cy[k]; p[2] = 0.5f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = cuv[k][0]; p[7] = cuv[k][1];
            }
        }
        // ---- vp (the BPX on-axis shape) ----
        static float bcP[16], bcV[16], bcp[16];
        perspective(bcP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(bcV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(bcp, bcP, bcV);
        // ---- Spot probes (inline clip projection through bcp - column-major;
        // the deep-shadow probe (0.3,0,0) inside the caster footprint, the
        // deep-lit probe (-1.5,0,0) outside it - both on the receiver plane).
        int bcsx = 0, bcsy = 0, bclx = 0, bcly = 0;
        {
            float cwv = bcp[3] * 0.3f + bcp[15];
            float cxv = bcp[0] * 0.3f + bcp[12];
            float cyv = bcp[1] * 0.3f + bcp[13];
            bcsx = (int)((cxv / cwv * 0.5f + 0.5f) * (float)W);
            bcsy = (int)((0.5f - cyv / cwv * 0.5f) * (float)H);
            cwv = bcp[3] * -1.5f + bcp[15];
            cxv = bcp[0] * -1.5f + bcp[12];
            cyv = bcp[1] * -1.5f + bcp[13];
            bclx = (int)((cxv / cwv * 0.5f + 0.5f) * (float)W);
            bcly = (int)((0.5f - cyv / cwv * 0.5f) * (float)H);
        }
        // ---- BCX0 state: PBR OFF + MRT OFF + every route CLEAR + defaults ----
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BCX0 PBR OFF (the binary lane) rc");
        CHECK(nh3d_use_mrt_3d(0) == 0, "BCX0 MRT OFF rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BCX0 unlit OFF rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BCX0 albedo WHITE rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BCX0 emission ZERO rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BCX0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BCX0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BCX0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BCX0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "BCX0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BCX0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "BCX0 EMI route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BCX0 base route clear rc");
        // The shadow volume resets to the BPX documented convention (half 8 /
        // near 8 / far 40 / eye 24), the CASCADE knob ON (blend 0.5), and the
        // map to ALL-LIT (light LAST so it clears whatever the setters touched;
        // the invalidation policy extends to live cascade textures).
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BCX0 shadow volume reset rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BCX0 eye distance reset rc");
        CHECK(nh3d_shadow_set_cascade_3d(1, 0.5f) == 0, "BCX0 cascade knob ON rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BCX0 shadow all-lit reset rc");
        // ---- the witness atlas: left RED / right BLUE (the BPX carrier verbatim).
        static uint8_t bcka[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { bcka[i] = 255; bcka[i+1] = 0;   bcka[i+2] = 0; }
                else        { bcka[i] = 0;   bcka[i+1] = 0;   bcka[i+2] = 255; }
                bcka[i+3] = 255;
            }
        }
        CHECK(nh_upload_atlas(bcka, 64, 64) == 1, "BCX0 atlas upload rc");
        // The rebuild trigger (the BPX witness's ordering-safe shape): the neutral
        // CLAMP+LINEAR enums == today's fixed convention expressed as enums; the
        // set recaptures the NEW atlas view in every live group.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BCX0 atlas-sampler rebuild trigger rc");
        // ---- the cascade maps: render the CASTER ALONE into BOTH ranges (the
        // receiver never casts - it is drawn to the scene target AFTER this
        // pass; the BINARY map stays ALL-LIT - the F2 control). ----
        static const uint64_t bcvo[1] = { 0u };
        static const uint64_t bcvn[1] = { 4u };
        static const uint64_t bcio[1] = { 0u };
        static const uint64_t bcin[1] = { 6u };
        CHECK(nh3d_shadow_cascade_render_3d(bccst, 4, bcidx, 6, bcvo, bcvn, bcio, bcin, 1, 1) == 0,
              "BCX caster cascade render rc");
        #define BCA_DRAW(stream, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, bcidx, 6, bcp, malA, (amb), (clear))
        // ---- BCX1. DISCRIMINATION UNDER RENDERED CASCADE SHADOWING ----
        // F1: cascade ON + base ON -> the CASCADE-uv1 composition (the gated
        // uv1 sample modulated by the per-range SINGLE-TAP factor over the
        // RENDERED caster cascade map). F2: cascade OFF + base ON + alpha 1.0
        // -> the binuv1 fall-through (the SAME gated sample, the single-tap
        // binary factor over the ALL-LIT binary map). The frames DIFFER exactly
        // at the recorded shadow footprint (the cascade stage is single-tap per
        // range - NO penumbra: F1's B channel is EXTREME everywhere, 0 inside
        // the footprint and 255 outside; F2 is 255 everywhere on the quad). At
        // every differing pixel: F2's B channel 255 (all-lit), F1's B channel 0
        // (deep-shadow), and the hue channels are IDENTICAL (both zero on the
        // BLUE texel - a uv0 mis-route would flip the R/G pattern).
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BCX1 base route ON rc");
        static uint8_t bcf1[W * H * 4];
        static uint8_t bcf2[W * H * 4];
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX1 casc-uv1 draw rc");
        CHECK(nh_composite() == 0, "BCX1 composite");
        CHECK(nh_copy_pixels(bcf1, (size_t)(W * H * 4)) == 0, "BCX1 copy");
        CHECK(nh3d_shadow_set_cascade_3d(0, 0.5f) == 0, "BCX1 cascade OFF rc");
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX1 binuv1 draw rc");
        CHECK(nh_composite() == 0, "BCX1 composite 2");
        CHECK(nh_copy_pixels(bcf2, (size_t)(W * H * 4)) == 0, "BCX1 copy 2");
        int bcdiff = 0, bcdeep = 0, bchue = 0;
        for (int y = 0; y < H; y++) {
            for (int x = 0; x < W; x++) {
                size_t i = ((size_t)y * W + (size_t)x) * 4;
                if (bcf1[i] != bcf2[i] || bcf1[i+1] != bcf2[i+1] || bcf1[i+2] != bcf2[i+2]) {
                    bcdiff++;
                    if (bcf2[i] == 255 && bcf1[i] == 0) bcdeep++;
                    if (bcf1[i+1] == bcf2[i+1] && bcf1[i+2] == bcf2[i+2]) bchue++;
                }
            }
        }
        printf("[hdcheck] BCA1 discrimination diff=%d deep=%d hue=%d\n", bcdiff, bcdeep, bchue);
        CHECK(bcdiff > 0, "BCX1 the shadow footprint exists (casc-uv1 != binuv1 under rendered cascade shadowing)");
        CHECK(bcdeep == bcdiff, "BCX1 EVERY differing pixel: F2 B=255 all-lit + F1 B=0 deep-shadow (the single-tap cascade factor is EXTREME)");
        CHECK(bchue == bcdiff, "BCX1 EVERY differing pixel: hue channels identical (no uv0 mis-route)");
        // The convergence face (the R103 N3 pattern): deep-extreme pixels are
        // IDENTICAL across the two stages - count the converged extreme pixels
        // (the quad's deep-lit regions away from the footprint).
        int bcconv = 0;
        for (int y = 0; y < H; y++) {
            for (int x = 0; x < W; x++) {
                size_t i = ((size_t)y * W + (size_t)x) * 4;
                if (bcf1[i] == bcf2[i] && (bcf1[i] == 0 || bcf1[i] == 255) && bcf1[i+2] == 0 && bcf1[i+1] == 0) bcconv++;
            }
        }
        printf("[hdcheck] BCA1 converged-extreme pixels=%d\n", bcconv);
        CHECK(bcconv > 0, "BCX1 deep-extreme pixels CONVERGE across the two stages (the R103 N3 pattern)");
        // The spot oracles: the deep-shadow probe reads BLACK EXACTLY (btex * 0)
        // in F1 and the deep-lit probe reads BLUE EXACTLY in BOTH frames (the
        // converged extreme).
        CHECK(UPXC(bcf1, bcsx, bcsy, 0) == 0 && UPXC(bcf1, bcsx, bcsy, 1) == 0 && UPXC(bcf1, bcsx, bcsy, 2) == 0,
              "BCX1 deep-shadow spot BLACK EXACT (the cascade map's recorded content consumed)");
        CHECK(UPXC(bcf1, bclx, bcly, 0) == 255 && UPXC(bcf1, bclx, bcly, 1) == 0 && UPXC(bcf1, bclx, bcly, 2) == 0
              && UPXC(bcf2, bclx, bcly, 0) == 255 && UPXC(bcf2, bclx, bcly, 1) == 0 && UPXC(bcf2, bclx, bcly, 2) == 0,
              "BCX1 deep-lit spot BLUE EXACT in BOTH frames (convergence)");
        // ---- BCX2. MESH-GATE INERTNESS through the CASCADE stage: the uv1-less
        // twin + base ON -> the gate fails -> INERT-to-factors-only -> the
        // white-literal btex -> out = white * lam * sh over the ALL-LIT map =
        // WHITE (255,255,255) EXACTLY (NEVER a uv0 landing - the red-side
        // bytes would show if the gate leaked; NEVER the blue-side bytes of
        // BCX1's F1). The shadow state resets to ALL-LIT first (volume + eye +
        // light LAST - the invalidation policy clears the live cascade maps).
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BCX2 shadow volume reset rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BCX2 eye distance reset rc");
        CHECK(nh3d_shadow_set_cascade_3d(1, 0.5f) == 0, "BCX2 cascade ON rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BCX2 shadow all-lit reset rc");
        static uint8_t bcf3[W * H * 4];
        CHECK(BCA_DRAW(bctw, 0.0f, 1) == 0, "BCX2 gate-twin draw rc");
        CHECK(nh_composite() == 0, "BCX2 composite");
        CHECK(nh_copy_pixels(bcf3, (size_t)(W * H * 4)) == 0, "BCX2 copy");
        CHECK(UPXC(bcf3, bcsx, bcsy, 0) == 255 && UPXC(bcf3, bcsx, bcsy, 1) == 255 && UPXC(bcf3, bcsx, bcsy, 2) == 255,
              "BCX2 gate failure -> INERT factors-only -> white EXACT (never a uv0 landing)");
        int bcd2 = 0;
        for (size_t k = 0; k < sizeof(bcf1); k++) { if (bcf1[k] != bcf3[k]) bcd2++; }
        printf("[hdcheck] BCA2 gate-inert vs-F1 framediff=%d\n", bcd2);
        CHECK(bcd2 > 0, "BCX2 gate-inert frame differs from the routed frame (the gate is load-bearing)");
        // ---- BCX3. DETERMINISM: the BCX1 F1 state re-rendered twice (each a
        // FULL clear_first restart) byte-identical AND equal to F1 (no state
        // drift across the sub-section). The caster cascade map must be
        // re-rendered (BCX2's all-lit reset cleared it).
        CHECK(nh3d_shadow_cascade_render_3d(bccst, 4, bcidx, 6, bcvo, bcvn, bcio, bcin, 1, 1) == 0,
              "BCX3 caster cascade re-render rc");
        static uint8_t bcf4a[W * H * 4], bcf4b[W * H * 4];
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX3 twin 1 draw rc");
        CHECK(nh_composite() == 0, "BCX3 twin 1 composite");
        CHECK(nh_copy_pixels(bcf4a, (size_t)(W * H * 4)) == 0, "BCX3 twin 1 copy");
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX3 twin 2 draw rc");
        CHECK(nh_composite() == 0, "BCX3 twin 2 composite");
        CHECK(nh_copy_pixels(bcf4b, (size_t)(W * H * 4)) == 0, "BCX3 twin 2 copy");
        int bcd3 = 0, bcd4 = 0;
        for (size_t k = 0; k < sizeof(bcf4b); k++) { if (bcf4a[k] != bcf4b[k]) bcd3++; }
        for (size_t k = 0; k < sizeof(bcf4a); k++) { if (bcf1[k] != bcf4a[k]) bcd4++; }
        printf("[hdcheck] BCA3 determinism framediff=%d vs-F1 framediff=%d\n", bcd3, bcd4);
        CHECK(bcd3 == 0, "BCX3 twin renders byte-identical (determinism)");
        CHECK(bcd4 == 0, "BCX3 frame matches the BCX1 F1 frame (no state drift)");
        // ---- BCX4. RESIZE-CAPTURE PARTICIPATION (the part-20 crux): the
        // DEDICATED bind group joins the scene-resize rebuild list as site 18
        // (BOTH slot-0 cascade views passed EXPLICITLY from the freshly
        // recreated set - the sites 11/12 rebind shape). A resize WHILE the
        // variant is live must rebuild it against the NEW cascade views:
        // resize to 256, re-render the caster, redraw -> the error counter must
        // stay CLEAN (a stale capture would sample the destroyed old view: a
        // validation error at draw time - counter dirty - or wrong-map pixels);
        // then resize BACK to 512, re-render, redraw -> BYTE-IDENTICAL to F1
        // (the full round-trip through TWO resize rebuilds of the dedicated
        // group).
        CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "BCX4 resize to 256 rc");
        CHECK(nh3d_shadow_cascade_render_3d(bccst, 4, bcidx, 6, bcvo, bcvn, bcio, bcin, 1, 1) == 0,
              "BCX4 caster re-render at 256 rc");
        static uint8_t bcf5[W * H * 4];
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX4 256 draw rc");
        CHECK(nh_composite() == 0, "BCX4 composite");
        CHECK(nh_copy_pixels(bcf5, (size_t)(W * H * 4)) == 0, "BCX4 copy");
        int bcd5 = 0;
        for (size_t k = 0; k < sizeof(bcf5); k++) { if (bcf1[k] != bcf5[k]) bcd5++; }
        printf("[hdcheck] BCA4 256-resize vs-F1 framediff=%d\n", bcd5);
        CHECK(nh3d_error_gen() == bcagen0, "BCX4 error counter clean after the 256 resize rebuild");
        CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "BCX4 resize back to 512 rc");
        CHECK(nh3d_shadow_cascade_render_3d(bccst, 4, bcidx, 6, bcvo, bcvn, bcio, bcin, 1, 1) == 0,
              "BCX4 caster re-render at 512 rc");
        static uint8_t bcf6[W * H * 4];
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX4 512 draw rc");
        CHECK(nh_composite() == 0, "BCX4 composite 2");
        CHECK(nh_copy_pixels(bcf6, (size_t)(W * H * 4)) == 0, "BCX4 copy 2");
        int bcd6 = 0;
        for (size_t k = 0; k < sizeof(bcf6); k++) { if (bcf1[k] != bcf6[k]) bcd6++; }
        printf("[hdcheck] BCA4 512-roundtrip vs-F1 framediff=%d\n", bcd6);
        CHECK(bcd6 == 0, "BCX4 the 512 round-trip frame is BYTE-IDENTICAL to F1 (the dedicated group survived TWO resize rebuilds)");
        CHECK(nh3d_error_gen() == bcagen0, "BCX4 error counter clean after the 512 resize rebuild");
        // ---- BCX5. SLOT-REBUILD + ATLAS-SAMPLER PATH PARTICIPATIONS (the
        // other two rebuild paths): the dedicated group joins nh3d_slot_rebuild
        // as the ninth pointer + nh3d_atlas_samp_rebuild as the fourteenth
        // entry. Each path fires WHILE the variant is live with NEUTRAL content
        // (the same CLAMP+LINEAR enums re-set; a white 4x4 MR slot texture the
        // casc-uv1 stage reads NO binding of): every redraw must stay
        // BYTE-IDENTICAL to F1 (the rebuilt group works + the participations
        // are hygiene-neutral) with the counter clean throughout.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BCX5 atlas-sampler re-set rc");
        static uint8_t bcf7[W * H * 4];
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX5 post-sampler draw rc");
        CHECK(nh_composite() == 0, "BCX5 composite");
        CHECK(nh_copy_pixels(bcf7, (size_t)(W * H * 4)) == 0, "BCX5 copy");
        int bcd7 = 0;
        for (size_t k = 0; k < sizeof(bcf7); k++) { if (bcf1[k] != bcf7[k]) bcd7++; }
        printf("[hdcheck] BCA5 atlas-path vs-F1 framediff=%d\n", bcd7);
        CHECK(bcd7 == 0, "BCX5 the atlas-sampler-path rebuild keeps the frame BYTE-IDENTICAL (path 3 live)");
        static uint8_t bcwht[4 * 4 * 4];
        memset(bcwht, 255, sizeof(bcwht));
        CHECK(nh3d_set_slot_texture_3d(0, bcwht, 4, 4) == 0, "BCX5 slot-texture set rc");
        static uint8_t bcf8[W * H * 4];
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX5 post-slot draw rc");
        CHECK(nh_composite() == 0, "BCX5 composite 2");
        CHECK(nh_copy_pixels(bcf8, (size_t)(W * H * 4)) == 0, "BCX5 copy 2");
        int bcd8 = 0;
        for (size_t k = 0; k < sizeof(bcf8); k++) { if (bcf1[k] != bcf8[k]) bcd8++; }
        printf("[hdcheck] BCA5 slot-path vs-F1 framediff=%d\n", bcd8);
        CHECK(bcd8 == 0, "BCX5 the slot-rebuild-path rebuild keeps the frame BYTE-IDENTICAL (path 2 live; the stage reads no slot binding)");
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "BCX5 slot-texture clear rc");
        static uint8_t bcf9[W * H * 4];
        CHECK(BCA_DRAW(bcrecv, 0.0f, 1) == 0, "BCX5 post-clear draw rc");
        CHECK(nh_composite() == 0, "BCX5 composite 3");
        CHECK(nh_copy_pixels(bcf9, (size_t)(W * H * 4)) == 0, "BCX5 copy 3");
        int bcd9 = 0;
        for (size_t k = 0; k < sizeof(bcf9); k++) { if (bcf1[k] != bcf9[k]) bcd9++; }
        printf("[hdcheck] BCA5 slot-clear vs-F1 framediff=%d\n", bcd9);
        CHECK(bcd9 == 0, "BCX5 the slot-clear rebuild keeps the frame BYTE-IDENTICAL");
        CHECK(nh3d_error_gen() == bcagen0, "BCX5 error counter clean across both sampler/slot paths");
        // ---- BCX6. TERMINAL HYGIENE: cascade OFF + the route/state restored +
        // the shadow map back to ALL-LIT + the error counter STILL at the
        // section baseline (the whole section fired ZERO Path-A errors).
        CHECK(nh3d_shadow_set_cascade_3d(0, 0.5f) == 0, "BCX6 cascade OFF rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BCX6 base route clear rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BCX6 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BCX6 emission restore rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BCX6 alpha restore rc");
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "BCX6 atlas-sampler clear rc");
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BCX6 shadow volume restore rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BCX6 eye distance restore rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BCX6 shadow all-lit restore rc");
        CHECK(nh3d_error_gen() == bcagen0, "BCX6 error counter unchanged across the whole section");
    }
    // SECTION BUC (Arc C part 21): USER+uv1 PRELUDE-CONTRACT EXTENSION - the
    // shader arc's LAST deferred stage-knob composition post-R146 ("USER+uv1
    // composition (contract arc - prelude-contract extension + binding-order
    // hazard; the LAST deferred stage-knob composition)"). R144's feasibility
    // matrix (e) DEFERRED the USER stage as CONTRACT-blocked: the engine
    // cannot inject gated-base semantics into user-authored fragments (it can
    // only PROVIDE uv1 + UvcU for the user shader to CONSUME), and the naive
    // composition over the shared uv1 layout hits the binding-order silent-
    // wrong class (the uv1 layout swaps MatU@5/BiasU@6 vs the user prelude's
    // documented main order). THIS section witnesses the landing: the extended
    // prelude (kUserUv1Prelude) + the DEDICATED 14-entry layout (the MAIN
    // binding order PRESERVED - the hazard resolved by construction) + the
    // stride-60 vertex state sharing the part-14 uv1 resources + the new
    // resize capture site (scene-resize nb[] site 19 + the slot-rebuild tenth
    // pointer + the atlas-sampler-rebuild fifteenth entry). WITNESS CARRIER:
    // the BPX quad family (camera E=(0,0,7); light malA=(0,0,1) - lam = 1.0
    // EXACT on the +Z normals; uv0=(0.4,0.4) -> the ATLAS's LEFT half (RED),
    // uv1=(0.6,0.6) -> its RIGHT half (BLUE)). THE BINDING-ORDER TEETH (the
    // section's core): the ORDER source reads biasu.bias (prelude @5) + a
    // SELF-DECLARED matu.ar (@6 - the subset-binding precedent) + btex.r via
    // the documented uvc.base_uv1 gate; with bias 0.05 + albedo 0.2 the routed
    // frame's center carries R=13 (biasu.bias) + G=51 (matu.ar) + B=0 (BLUE
    // via uv1) - a uv1-order mapping would swap R/G (the P0 probe's F3a pair,
    // witnessed here through the PRODUCTION lane). THE PARITY witness: the
    // CORE source (return btex gated) under UNLIT + WHITE albedo renders
    // BYTE-IDENTICALLY to the binuv1 fall-through (the user-consumed provision
    // matches the engine-provided semantics EXACTLY).
    {
        int bucgen0 = nh3d_error_gen();
        nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)
        // ---- scene streams: the receiver quad (stride-60) + its uv1-less
        // gate-failure twin (the BPX carrier verbatim). ----
        static float bucrecv[4 * 15];
        static float buctw[4 * 15];
        static uint16_t bucid[6] = { 0, 1, 2, 0, 2, 3 };
        {
            static const float rx[4] = { -2.0f, 2.0f, 2.0f, -2.0f };
            static const float ry[4] = { -2.0f, -2.0f, 2.0f, 2.0f };
            for (int k = 0; k < 4; k++) {
                float *p = bucrecv + k * 15;
                p[0] = rx[k]; p[1] = ry[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;          // nrm +Z
                p[6] = 0.4f; p[7] = 0.4f;                        // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.6f; p[13] = 0.6f;                      // uv1 -> BLUE half
                p[14] = 1.0f;                                    // presence flag
            }
            memcpy(buctw, bucrecv, sizeof(bucrecv));
            for (int k = 0; k < 4; k++) buctw[k * 15 + 14] = 0.0f; // gate-failure twin
        }
        // ---- vp (the BPX on-axis shape) ----
        static float buP[16], buV[16], buc[16];
        perspective(buP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(buV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(buc, buP, buV);
        // ---- BCX0 state: PBR OFF + MRT OFF + every route CLEAR + the teeth
        // values (bias 0.05 -> R=13; albedo 0.2 -> matu.ar -> G=51). ----
        CHECK(nh3d_set_material_pbr_3d(0) == 0, "BCX0 PBR OFF (the binary lane) rc");
        CHECK(nh3d_use_mrt_3d(0) == 0, "BCX0 MRT OFF rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BCX0 unlit OFF rc");
        CHECK(nh3d_set_material_3d(0.2f, 0.2f, 0.2f, 0.0f, 1.0f) == 0, "BCX0 albedo 0.2 rc (the matu.ar teeth value)");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BCX0 emission ZERO rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BCX0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BCX0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BCX0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BCX0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "BCX0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BCX0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "BCX0 EMI route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BCX0 base route clear rc");
        CHECK(nh3d_shadow_set_bias_3d(0.05f) == 0, "BCX0 bias 0.05 rc (the biasu.bias teeth value; the [0, 0.1] domain)");
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BCX0 shadow volume reset rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BCX0 eye distance reset rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BCX0 shadow all-lit reset rc");
        // ---- the witness atlas: left RED / right BLUE (the BPX carrier verbatim).
        static uint8_t buca[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { buca[i] = 255; buca[i+1] = 0;   buca[i+2] = 0; }
                else        { buca[i] = 0;   buca[i+1] = 0;   buca[i+2] = 255; }
                buca[i+3] = 255;
            }
        }
        CHECK(nh_upload_atlas(buca, 64, 64) == 1, "BCX0 atlas upload rc");
        // The rebuild trigger (the BPX witness's ordering-safe shape): the neutral
        // CLAMP+LINEAR enums == today's fixed convention expressed as enums; the
        // set recaptures the NEW atlas view in every live group.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BCX0 atlas-sampler rebuild trigger rc");
        #define BUC_DRAW(stream, amb, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, bucid, 6, buc, malA, (amb), (clear))
        size_t bci = ((size_t)32 * W + 32) * 4;
        // ---- BCX1. BINDING-ORDER TEETH + uv1/UvcU CONSUMPTION ----
        // The ORDER source: reads biasu.bias (the prelude's @5 declaration) +
        // a SELF-DECLARED matu.ar (@6) + btex.r via the DOCUMENTED gate
        // (uvc.base_uv1 > 0.5 -> textureSample(tex, samp, i.uv1)). With bias
        // 0.25 + albedo 0.2 + the gate ON over the gate-passing stream, the
        // center pixel carries BGRA (0, 51, 13, 255) EXACTLY: B=0 (the BLUE
        // texel's r - the uv1 interpolant ALIVE + the UvcU flag consumed),
        // G=51 (matu.ar 0.2 - the @6 binding reads MATU bytes), R=13
        // (biasu.bias 0.05 - the @5 binding reads BIASU bytes: the MAIN order
        // preserved - a uv1-order mapping would render (0, 13, 51, 255), the
        // P0 probe's F3a-hazard pair).
        static const char buWgslOrder[] =
            "struct MatU {\n"
            "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
            "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
            "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
            "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
            "};\n"
            "@group(0) @binding(6) var<uniform> matu: MatU;\n"
            "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
            "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
            "    if (uvc.base_uv1 > 0.5) {\n"
            "        btex = textureSample(tex, samp, i.uv1);\n"
            "    }\n"
            "    return vec4f(biasu.bias, matu.ar, btex.r, 1.0);\n"
            "}\n";
        CHECK(nh3d_set_user_shader_3d((const uint8_t *)buWgslOrder, strlen(buWgslOrder)) == 0, "BCX1 set order-teeth source rc");
        CHECK(nh3d_use_user_shader_3d(1) == 0, "BCX1 enable rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BCX1 base route ON rc");
        static uint8_t buf1[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX1 user-uv1 draw rc");
        CHECK(nh_composite() == 0, "BCX1 composite");
        CHECK(nh_copy_pixels(buf1, (size_t)(W * H * 4)) == 0, "BCX1 copy");
        printf("[hdcheck] BUC1 center BGRA=(%d,%d,%d,%d)\n", buf1[bci], buf1[bci+1], buf1[bci+2], buf1[bci+3]);
        CHECK(buf1[bci] == 0 && buf1[bci+1] == 51 && buf1[bci+2] == 13 && buf1[bci+3] == 255,
              "BCX1 oracle EXACT: uv1-BLUE via i.uv1 (B=0) + matu.ar 51 (G) + biasu.bias 13 (R) - the MAIN binding order reads BOTH uniforms correctly (the binding-order hazard RESOLVED by the dedicated layout)");
        // ---- BCX2. GATE-INERTNESS (the uv1-less twin) ----
        // The gate fails (every presence flag 0.0) -> the routing rule rides
        // base_on 0 -> the user shader's DOCUMENTED gate skips the sample ->
        // the white-literal INERT default: B=255 (btex.r of white), the uniform
        // channels unchanged. NEVER a uv0 landing (a leaked uv0 sample would
        // read the RED texel - btex.r = 1 - indistinguishable on THIS channel,
        // but the engine-side guarantee is structural: flag 0 means NO sample
        // runs at all; the framediff vs the routed frame proves the flag is
        // load-bearing).
        static uint8_t buf2[W * H * 4];
        CHECK(BUC_DRAW(buctw, 0.0f, 1) == 0, "BCX2 gate-twin draw rc");
        CHECK(nh_composite() == 0, "BCX2 composite");
        CHECK(nh_copy_pixels(buf2, (size_t)(W * H * 4)) == 0, "BCX2 copy");
        printf("[hdcheck] BUC2 center BGRA=(%d,%d,%d,%d)\n", buf2[bci], buf2[bci+1], buf2[bci+2], buf2[bci+3]);
        CHECK(buf2[bci] == 255 && buf2[bci+1] == 51 && buf2[bci+2] == 13 && buf2[bci+3] == 255,
              "BCX2 gate failure -> INERT white-literal EXACT (the user shader's documented gate skips the sample; the UvcU flag rode 0)");
        int bcd1 = 0;
        for (size_t k = 0; k < sizeof(buf1); k++) { if (buf1[k] != buf2[k]) bcd1++; }
        printf("[hdcheck] BUC2 inert-vs-routed framediff=%d\n", bcd1);
        CHECK(bcd1 > 0, "BCX2 the inert frame differs from the routed frame (the UvcU provision is load-bearing)");
        // ---- BCX3. PARITY WITH THE ENGINE-PROVIDED SEMANTICS ----
        // Re-register the CONSUMPTION-CORE source (return btex gated - the
        // contract's documented shape verbatim) under the parity carrier
        // (UNLIT ON + albedo WHITE + emission ZERO: the binuv1 fall-through
        // reduces to out = btex EXACTLY). F1: USER ON + base ON -> the
        // USER+uv1 lane -> the USER-consumed BLUE-via-uv1. F2: USER OFF +
        // base ON -> the binuv1 fall-through -> the engine-provided BLUE. The
        // two frames must be BYTE-IDENTICAL (the provision matches the
        // semantics). F3: USER OFF + base OFF -> split-when-inert -> the
        // standard binary UNLIT chain samples uv0 -> RED (the absent-byte-
        // identity anchor).
        static const char buWgslCore[] =
            "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
            "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
            "    if (uvc.base_uv1 > 0.5) {\n"
            "        btex = textureSample(tex, samp, i.uv1);\n"
            "    }\n"
            "    return btex;\n"
            "}\n";
        CHECK(nh3d_set_user_shader_3d((const uint8_t *)buWgslCore, strlen(buWgslCore)) == 0, "BCX3 set core source rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "BCX3 unlit ON rc (the parity carrier)");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BCX3 albedo WHITE rc");
        static uint8_t buf3[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX3 user-consumed draw rc");
        CHECK(nh_composite() == 0, "BCX3 composite");
        CHECK(nh_copy_pixels(buf3, (size_t)(W * H * 4)) == 0, "BCX3 copy");
        CHECK(buf3[bci] == 255 && buf3[bci+1] == 0 && buf3[bci+2] == 0 && buf3[bci+3] == 255,
              "BCX3 user-consumed BLUE-via-uv1 EXACT (the documented gate shape; raw BGRA B=255)");
        CHECK(nh3d_use_user_shader_3d(0) == 0, "BCX3 disable rc");
        static uint8_t buf4[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX3 binuv1 control draw rc");
        CHECK(nh_composite() == 0, "BCX3 composite 2");
        CHECK(nh_copy_pixels(buf4, (size_t)(W * H * 4)) == 0, "BCX3 copy 2");
        CHECK(buf4[bci] == 255 && buf4[bci+1] == 0 && buf4[bci+2] == 0 && buf4[bci+3] == 255,
              "BCX3 engine-provided BLUE-via-uv1 EXACT (the binuv1 control; raw BGRA B=255)");
        int bcd3 = 0;
        for (size_t k = 0; k < sizeof(buf3); k++) { if (buf3[k] != buf4[k]) bcd3++; }
        printf("[hdcheck] BUC3 user-vs-binuv1 framediff=%d\n", bcd3);
        CHECK(bcd3 == 0, "BCX3 user-consumed == engine-provided BYTE-IDENTICAL (the provision matches the semantics)");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BCX3 base route OFF rc");
        static uint8_t buf5[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX3 default draw rc");
        CHECK(nh_composite() == 0, "BCX3 composite 3");
        CHECK(nh_copy_pixels(buf5, (size_t)(W * H * 4)) == 0, "BCX3 copy 3");
        CHECK(buf5[bci] == 0 && buf5[bci+1] == 0 && buf5[bci+2] == 255 && buf5[bci+3] == 255,
              "BCX3 default uv0-RED EXACT (the absent-byte-identity anchor: no route -> the standard chain; raw BGRA R=255)");
        // ---- BCX4. DETERMINISM + RESTORE ----
        // The BCX3 F1 state re-rendered twice (byte-identical twins); then the
        // restore (USER OFF + base OFF) redraws BYTE-IDENTICALLY to F3
        // (bidirectional - no state drift across the section).
        CHECK(nh3d_use_user_shader_3d(1) == 0, "BCX4 re-enable rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BCX4 base route ON rc");
        static uint8_t buf6[W * H * 4];
        static uint8_t buf7[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX4 twin 1 draw rc");
        CHECK(nh_composite() == 0, "BCX4 composite");
        CHECK(nh_copy_pixels(buf6, (size_t)(W * H * 4)) == 0, "BCX4 copy");
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX4 twin 2 draw rc");
        CHECK(nh_composite() == 0, "BCX4 composite 2");
        CHECK(nh_copy_pixels(buf7, (size_t)(W * H * 4)) == 0, "BCX4 copy 2");
        int bcd4 = 0, bcd5 = 0;
        for (size_t k = 0; k < sizeof(buf3); k++) { if (buf3[k] != buf6[k]) bcd4++; }
        for (size_t k = 0; k < sizeof(buf6); k++) { if (buf6[k] != buf7[k]) bcd5++; }
        printf("[hdcheck] BUC4 twin framediffs vs-F1=%d/%d\n", bcd4, bcd5);
        CHECK(bcd4 == 0 && bcd5 == 0, "BCX4 twin renders byte-identical (determinism)");
        CHECK(nh3d_use_user_shader_3d(0) == 0, "BCX4 disable rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BCX4 base route OFF rc");
        static uint8_t buf8[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX4 restore draw rc");
        CHECK(nh_composite() == 0, "BCX4 composite 3");
        CHECK(nh_copy_pixels(buf8, (size_t)(W * H * 4)) == 0, "BCX4 copy 3");
        int bcd6 = 0;
        for (size_t k = 0; k < sizeof(buf5); k++) { if (buf5[k] != buf8[k]) bcd6++; }
        printf("[hdcheck] BUC4 restore vs-default framediff=%d\n", bcd6);
        CHECK(bcd6 == 0, "BCX4 the restore frame is BYTE-IDENTICAL to the default (bidirectional restore)");
        // ---- BCX5. RESIZE-CAPTURE PARTICIPATION (site 19) ----
        // The DEDICATED bind group joins the scene-resize rebuild list as site
        // 19 (it captures g_3d_shview at binding 3 exactly like the main
        // layout). A resize WHILE the variant is live must rebuild it against
        // the NEW view: resize to 256, redraw -> BYTE-IDENTICAL to the BCX3 F1
        // frame (the rebuilt group works; a stale capture would sample the
        // destroyed old view - the counter-dirty or wrong-pixel class); then
        // resize BACK to 512, redraw -> BYTE-IDENTICAL again (the full
        // round-trip through TWO resize rebuilds of the dedicated group).
        CHECK(nh3d_use_user_shader_3d(1) == 0, "BCX5 re-enable rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BCX5 base route ON rc");
        CHECK(nh3d_shadow_set_resolution_3d(256) == 0, "BCX5 resize to 256 rc");
        static uint8_t buf9[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX5 256 draw rc");
        CHECK(nh_composite() == 0, "BCX5 composite");
        CHECK(nh_copy_pixels(buf9, (size_t)(W * H * 4)) == 0, "BCX5 copy");
        int bcd7 = 0;
        for (size_t k = 0; k < sizeof(buf3); k++) { if (buf3[k] != buf9[k]) bcd7++; }
        printf("[hdcheck] BUC5 256-resize vs-F1 framediff=%d\n", bcd7);
        CHECK(bcd7 == 0, "BCX5 the 256-resize rebuild keeps the frame BYTE-IDENTICAL (site 19 live)");
        CHECK(nh3d_error_gen() == bucgen0, "BCX5 error counter clean after the 256 resize rebuild");
        CHECK(nh3d_shadow_set_resolution_3d(512) == 0, "BCX5 resize back to 512 rc");
        static uint8_t buf10[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX5 512 draw rc");
        CHECK(nh_composite() == 0, "BCX5 composite 2");
        CHECK(nh_copy_pixels(buf10, (size_t)(W * H * 4)) == 0, "BCX5 copy 2");
        int bcd8 = 0;
        for (size_t k = 0; k < sizeof(buf3); k++) { if (buf3[k] != buf10[k]) bcd8++; }
        printf("[hdcheck] BUC5 512-roundtrip vs-F1 framediff=%d\n", bcd8);
        CHECK(bcd8 == 0, "BCX5 the 512 round-trip frame is BYTE-IDENTICAL to F1 (the dedicated group survived TWO resize rebuilds)");
        CHECK(nh3d_error_gen() == bucgen0, "BCX5 error counter clean after the 512 resize rebuild");
        // ---- BCX6. SLOT-REBUILD + ATLAS-SAMPLER PATH PARTICIPATIONS ----
        // The dedicated group joins nh3d_slot_rebuild as the TENTH pointer +
        // nh3d_atlas_samp_rebuild as the FIFTEENTH entry. Each path fires
        // WHILE the variant is live with NEUTRAL content (the same CLAMP+LINEAR
        // enums re-set; a white 4x4 MR slot texture the user stage reads NO
        // binding of): every redraw must stay BYTE-IDENTICAL to F1 with the
        // counter clean throughout.
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BCX6 atlas-sampler re-set rc");
        static uint8_t buf11[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX6 post-sampler draw rc");
        CHECK(nh_composite() == 0, "BCX6 composite");
        CHECK(nh_copy_pixels(buf11, (size_t)(W * H * 4)) == 0, "BCX6 copy");
        int bcd9 = 0;
        for (size_t k = 0; k < sizeof(buf3); k++) { if (buf3[k] != buf11[k]) bcd9++; }
        printf("[hdcheck] BUC6 atlas-path vs-F1 framediff=%d\n", bcd9);
        CHECK(bcd9 == 0, "BCX6 the atlas-sampler-path rebuild keeps the frame BYTE-IDENTICAL (path 3 live)");
        static uint8_t buwht[4 * 4 * 4];
        memset(buwht, 255, sizeof(buwht));
        CHECK(nh3d_set_slot_texture_3d(0, buwht, 4, 4) == 0, "BCX6 slot-texture set rc");
        static uint8_t buf12[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX6 post-slot draw rc");
        CHECK(nh_composite() == 0, "BCX6 composite 2");
        CHECK(nh_copy_pixels(buf12, (size_t)(W * H * 4)) == 0, "BCX6 copy 2");
        int bcd10 = 0;
        for (size_t k = 0; k < sizeof(buf3); k++) { if (buf3[k] != buf12[k]) bcd10++; }
        printf("[hdcheck] BUC6 slot-path vs-F1 framediff=%d\n", bcd10);
        CHECK(bcd10 == 0, "BCX6 the slot-rebuild-path rebuild keeps the frame BYTE-IDENTICAL (path 2 live; the stage reads no slot binding)");
        CHECK(nh3d_clear_slot_texture_3d(0) == 0, "BCX6 slot-texture clear rc");
        static uint8_t buf13[W * H * 4];
        CHECK(BUC_DRAW(bucrecv, 0.0f, 1) == 0, "BCX6 post-clear draw rc");
        CHECK(nh_composite() == 0, "BCX6 composite 3");
        CHECK(nh_copy_pixels(buf13, (size_t)(W * H * 4)) == 0, "BCX6 copy 3");
        int bcd11 = 0;
        for (size_t k = 0; k < sizeof(buf3); k++) { if (buf3[k] != buf13[k]) bcd11++; }
        printf("[hdcheck] BUC6 slot-clear vs-F1 framediff=%d\n", bcd11);
        CHECK(bcd11 == 0, "BCX6 the slot-clear rebuild keeps the frame BYTE-IDENTICAL");
        CHECK(nh3d_error_gen() == bucgen0, "BCX6 error counter clean across both sampler/slot paths");
        // ---- BCX7. TERMINAL HYGIENE: the knob OFF + the route/state restored +
        // the bias back to DEFAULT + the shadow map ALL-LIT + the error counter
        // STILL at the section baseline (the whole section fired ZERO Path-A
        // errors).
        CHECK(nh3d_use_user_shader_3d(0) == 0, "BCX7 user knob OFF rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BCX7 base route clear rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BCX7 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BCX7 emission restore rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BCX7 alpha restore rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BCX7 unlit restore rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BCX7 occ strength restore rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BCX7 nrm scale restore rc");
        CHECK(nh3d_shadow_set_bias_3d(0.002f) == 0, "BCX7 bias default restore rc");
        CHECK(nh3d_shadow_set_volume_3d(8.0f, 8.0f, 40.0f) == 0, "BCX7 shadow volume restore rc");
        CHECK(nh3d_shadow_set_eye_dist_3d(24.0f) == 0, "BCX7 eye distance restore rc");
        CHECK(nh3d_shadow_set_light_3d(malA) == 0, "BCX7 shadow all-lit restore rc");
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "BCX7 atlas-sampler clear rc");
        CHECK(nh3d_error_gen() == bucgen0, "BCX7 error counter unchanged across the whole section");
    }
    // SECTION BD (Arc C deepening part 22 / W3 closure): texCoord-0 BASE sampling
    // on the uv1 variants - the shader arc's parity loose-end post-R147 closed
    // ("texCoord-0 base sampling on uv1 variants (W3 - flag 0 = no sampling)").
    // The R142-R147 gated var-btex shape leaves btex WHITE at base_uv1=0 (the
    // CPU arm's gate-failure INERT outcome) BUT DIVERGED from the CPU arm's
    // use_tex && !base_tex_uv1 path (sw3d.blood :1119-1121 / :1499-1501:
    // bu/bv = if base_tex_uv1 { su1/sv1 } else { su/sv }; condition use_tex &&
    // (!base_tex_uv1 || uv1_tri_ok)) - a uv1 variant entered via a SLOT route
    // (occ/mr/emi/nrm tex_coord==1) while the BASE texture is texCoord-0 sampled
    // base color WHITE on GPU but at UV0 on CPU. The part-22 third-state signal
    // (UvcU base_tex0 @12 - the pad slot RENAMED in the seven variants whose
    // stage never reads it; the composed tan+uv1 variant's DEDICATED sixth field
    // @20, buffer/entries 20B -> 24B) closes the gap: the gated sample gains an
    // `else if (uvc.base_tex0 > 0.5)` arm sampling the atlas through uv0. This
    // section witnesses: BD1 the WHITE default (base_tex0=0 - the pre-closure
    // behavior, byte-neutral); BD2 the PARITY (slot route + base_tex0=1 -> RED
    // via uv0, matching the CPU arm); BD3 the PRECEDENCE (base_tex0=1 AND
    // base_uv1=1 -> BLUE via uv1 - base_uv1 checked first); BD4 restore
    // neutrality; BD5 determinism + load-bearing teeth. WITNESS CARRIER: UNLIT
    // under PBR ON with albedo WHITE + emission ZERO - out = base + emv = btex
    // EXACTLY (the BU carrier verbatim). SCENE: the BU on-axis quad (uv0=(0.25,
    // 0.5) -> the ATLAS's LEFT half RED; uv1=(0.75,0.5) -> its RIGHT half BLUE).
    // ROUTING NOTE (the part-22 P0 probe's finding): a SLOT route enters the
    // uv1 variants ONLY under PBR ON (PBR OFF refuses slot requesters - the
    // binary-family variants are reached via base-only requests, i.e. with
    // base_tex_uv1=1, so they never exhibit the texCoord-0 divergence); the
    // multi-UV variant (fs_mesh_pbr_uv1) is the divergence carrier witnessed
    // here. BGRA read order: [+0]=B [+1]=G [+2]=R [+3]=A.
    {
        int bdgen0 = nh3d_error_gen();
        nh_set_gi(1.0f);
        // ---- scene stream: the stride-60 on-axis quad (the BU carrier verbatim)
        static float bdv[4 * 15];
        static uint16_t bidx[6];
        {
            static const float xs[4] = { -1.5f, 1.5f, 1.5f, -1.5f };
            static const float ys[4] = { -1.5f, -1.5f, 1.5f, 1.5f };
            for (int k = 0; k < 4; k++) {
                float *p = bdv + k * 15;
                p[0] = xs[k]; p[1] = ys[k]; p[2] = 0.0f;
                p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
                p[6] = 0.25f; p[7] = 0.5f;                            // uv0 -> RED half
                p[8] = 0.0f; p[9] = 0.0f; p[10] = 0.0f; p[11] = 0.0f; // tan ABSENT
                p[12] = 0.75f; p[13] = 0.5f;                          // uv1 -> BLUE half
                p[14] = 1.0f;                                         // presence flag
            }
            bidx[0] = 0; bidx[1] = 1; bidx[2] = 2; bidx[3] = 0; bidx[4] = 2; bidx[5] = 3;
        }
        // ---- vp (the BU on-axis shape)
        static float bdP[16], bdV[16], bdvp[16];
        perspective(bdP, 1.0471976f, 1.0f, 0.1f, 100.0f);
        q_look_at(bdV, 0.0f, 0.0f, 7.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.0f);
        q_m4mul(bdvp, bdP, bdV);
        static float bdlite[3] = { 0.0f, 0.0f, 1.0f };   // lam = 1.0 EXACT on +Z normals
        // ---- carrier state: PBR ON + UNLIT ON + albedo WHITE + emission ZERO
        // (out = btex EXACTLY); every routing flag CLEAR; BOTH base flags OFF.
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BD0 material (white albedo) rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BD0 emission zero rc");
        CHECK(nh3d_set_material_unlit_3d(1) == 0, "BD0 unlit ON (the witness carrier) rc");
        CHECK(nh3d_set_material_pbr_3d(1) == 0, "BD0 PBR ON (the routing precondition) rc");
        CHECK(nh3d_set_material_alpha_3d(1.0f) == 0, "BD0 alpha default rc");
        CHECK(nh3d_set_material_occ_strength_3d(1.0f) == 0, "BD0 occ strength default rc");
        CHECK(nh3d_set_material_nrm_scale_3d(1.0f) == 0, "BD0 nrm scale default rc");
        CHECK(nh3d_set_slot_uv1_3d(0, 0) == 0, "BD0 MR route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(1, 0) == 0, "BD0 NRM route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BD0 OCC route clear rc");
        CHECK(nh3d_set_slot_uv1_3d(3, 0) == 0, "BD0 EMI route clear rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BD0 base-uv1 route clear rc");
        CHECK(nh3d_set_material_base_tex0_3d(0) == 0, "BD0 base-tex0 third state clear rc");
        // ---- the witness atlas: left RED / right BLUE (the BU carrier verbatim)
        static uint8_t bdatlas[64 * 64 * 4];
        for (int y = 0; y < 64; y++) {
            for (int x = 0; x < 64; x++) {
                size_t i = ((size_t)y * 64 + (size_t)x) * 4;
                if (x < 32) { bdatlas[i] = 255; bdatlas[i+1] = 0;   bdatlas[i+2] = 0; }
                else        { bdatlas[i] = 0;   bdatlas[i+1] = 0;   bdatlas[i+2] = 255; }
                bdatlas[i+3] = 255;
            }
        }
        CHECK(nh_upload_atlas(bdatlas, 64, 64) == 1, "BD0 atlas upload rc");
        CHECK(nh3d_set_atlas_sampler_3d(33071, 33071, 9985, 9985) == 0, "BD0 atlas-sampler rebuild trigger rc");
        #define BD_DRAW(stream, clear) \
            nh_draw_mesh_uv1_3d((stream), 4, bidx, 6, bdvp, bdlite, 0.0f, (clear))
        int bdi = (32 * W + 32) * 4;   // center pixel
        // BD1. WHITE DEFAULT (base_tex0=0 + base_uv1=0 + the OCC slot route):
        // the pre-closure W3 behavior - no base signal rides, btex stays WHITE.
        // This pins the byte-neutral default (the divergence case renders WHITE).
        CHECK(nh3d_set_slot_uv1_3d(2, 1) == 0, "BD1 OCC route ON (the slot-route entry) rc");
        static uint8_t bdf1[W * H * 4];
        CHECK(BD_DRAW(bdv, 1) == 0, "BD1 white-default draw rc");
        CHECK(nh_composite() == 0, "BD1 composite");
        CHECK(nh_copy_pixels(bdf1, (size_t)(W * H * 4)) == 0, "BD1 copy");
        CHECK(bdf1[bdi + 0] == 255 && bdf1[bdi + 1] == 255 && bdf1[bdi + 2] == 255 && bdf1[bdi + 3] == 255,
              "BD1 base_tex0=0 -> WHITE (the pre-closure W3 default: no base signal)");
        // BD2. THE PARITY (base_tex0=1): the SAME slot-route draw with the third
        // state set -> the gated sample's else-if arm lands the atlas through
        // uv0 -> the LEFT half RED EXACTLY (the CPU arm's use_tex &&
        // !base_tex_uv1 outcome). The frame DIFFERS from BD1 (consumption).
        CHECK(nh3d_set_material_base_tex0_3d(1) == 0, "BD2 base-tex0 ON rc");
        static uint8_t bdf2[W * H * 4];
        CHECK(BD_DRAW(bdv, 1) == 0, "BD2 parity draw rc");
        CHECK(nh_composite() == 0, "BD2 composite");
        CHECK(nh_copy_pixels(bdf2, (size_t)(W * H * 4)) == 0, "BD2 copy");
        CHECK(bdf2[bdi + 0] == 0 && bdf2[bdi + 1] == 0 && bdf2[bdi + 2] == 255 && bdf2[bdi + 3] == 255,
              "BD2 base_tex0=1 -> RED texel via uv0 (W3 CLOSED: CPU parity, exact)");
        int bd2d = 0;
        for (size_t k = 0; k < sizeof(bdf1); k++) { if (bdf1[k] != bdf2[k]) bd2d++; }
        printf("[hdcheck] BD2 parity framediff=%d\n", bd2d);
        CHECK(bd2d > 0, "BD2 parity frame differs from the white-default frame (consumption)");
        // BD3. PRECEDENCE (base_tex0=1 AND base_uv1=1): the WGSL checks base_uv1
        // FIRST, so the inconsistent both-set state degrades to the uv1 routing
        // -> the RIGHT half BLUE EXACTLY (base_tex0 ignored; documented, not refused).
        CHECK(nh3d_set_material_base_tex_uv1_3d(1) == 0, "BD3 base-uv1 ON rc");
        static uint8_t bdf3[W * H * 4];
        CHECK(BD_DRAW(bdv, 1) == 0, "BD3 precedence draw rc");
        CHECK(nh_composite() == 0, "BD3 composite");
        CHECK(nh_copy_pixels(bdf3, (size_t)(W * H * 4)) == 0, "BD3 copy");
        CHECK(bdf3[bdi + 0] == 255 && bdf3[bdi + 1] == 0 && bdf3[bdi + 2] == 0 && bdf3[bdi + 3] == 255,
              "BD3 base_uv1 wins precedence -> BLUE texel via uv1 (exact)");
        // BD4. RESTORE NEUTRALITY: base_tex0=0 + base_uv1=0 + the slot route
        // clear restores the WHITE-default frame BYTE-IDENTICALLY (bidirectional).
        CHECK(nh3d_set_material_base_tex0_3d(0) == 0, "BD4 base-tex0 OFF rc");
        CHECK(nh3d_set_material_base_tex_uv1_3d(0) == 0, "BD4 base-uv1 OFF rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BD4 OCC route OFF rc");
        static uint8_t bdf4[W * H * 4];
        CHECK(BD_DRAW(bdv, 1) == 0, "BD4 restore draw rc");
        CHECK(nh_composite() == 0, "BD4 composite");
        CHECK(nh_copy_pixels(bdf4, (size_t)(W * H * 4)) == 0, "BD4 copy");
        int bd4d = 0;
        for (size_t k = 0; k < sizeof(bdf1); k++) { if (bdf1[k] != bdf4[k]) bd4d++; }
        printf("[hdcheck] BD4 restore vs-white-default framediff=%d\n", bd4d);
        CHECK(bd4d == 0, "BD4 restore -> WHITE-default frame BYTE-IDENTICAL (neutrality)");
        // BD5. DETERMINISM + LOAD-BEARING TEETH: the parity state (base_tex0=1 +
        // the slot route) drawn twice renders BYTE-IDENTICAL (no state drift) AND
        // DIFFERS from the white-default frame (the third state is consumed).
        CHECK(nh3d_set_slot_uv1_3d(2, 1) == 0, "BD5 OCC route ON rc");
        CHECK(nh3d_set_material_base_tex0_3d(1) == 0, "BD5 base-tex0 ON rc");
        static uint8_t bdf5a[W * H * 4], bdf5b[W * H * 4];
        CHECK(BD_DRAW(bdv, 1) == 0, "BD5 det draw A rc");
        CHECK(nh_composite() == 0, "BD5 composite A");
        CHECK(nh_copy_pixels(bdf5a, (size_t)(W * H * 4)) == 0, "BD5 copy A");
        CHECK(BD_DRAW(bdv, 1) == 0, "BD5 det draw B rc");
        CHECK(nh_composite() == 0, "BD5 composite B");
        CHECK(nh_copy_pixels(bdf5b, (size_t)(W * H * 4)) == 0, "BD5 copy B");
        int bd5d = 0;
        for (size_t k = 0; k < sizeof(bdf5a); k++) { if (bdf5a[k] != bdf5b[k]) bd5d++; }
        printf("[hdcheck] BD5 determinism framediff=%d\n", bd5d);
        CHECK(bd5d == 0, "BD5 determinism: double-run BYTE-IDENTICAL");
        int bd5bd = 0;
        for (size_t k = 0; k < sizeof(bdf1); k++) { if (bdf1[k] != bdf5a[k]) bd5bd++; }
        CHECK(bd5bd > 0, "BD5b parity frame differs from white-default (third state load-bearing)");
        // ---- BD6. TERMINAL HYGIENE: the third state + routes restored + the
        // carrier state restored + the error counter STILL at the section baseline
        // (the whole section fired ZERO Path-A errors).
        CHECK(nh3d_set_material_base_tex0_3d(0) == 0, "BD6 base-tex0 clear rc");
        CHECK(nh3d_set_slot_uv1_3d(2, 0) == 0, "BD6 OCC route clear rc");
        CHECK(nh3d_set_material_unlit_3d(0) == 0, "BD6 unlit restore rc");
        CHECK(nh3d_set_material_3d(1.0f, 1.0f, 1.0f, 0.0f, 1.0f) == 0, "BD6 material restore rc");
        CHECK(nh3d_set_material_emission_3d(0.0f, 0.0f, 0.0f) == 0, "BD6 emission restore rc");
        CHECK(nh3d_clear_atlas_sampler_3d() == 0, "BD6 atlas-sampler clear rc");
        CHECK(nh3d_error_gen() == bdgen0, "BD6 error counter unchanged across the whole section");
    }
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
# Arc C part 4: the PRE-LANE U2 refusals need a FRESH process (the full run
# leaves the particle lane LIVE from section Y): cover / cover-view / step-
# indirect BEFORE any seed refuse closed (rc 1, counter unchanged).
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/hd_check" zpre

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
    // ---- ROUND 107: cross-lane PBR parity - the FLAGSHIP witness -----------
    // The TRUE engine-own oracle runs HERE: niubee.runtime.pbr_shade (the CPU
    // lane's actual kernel, NOT a port) computes the expected shade for the
    // SAME inputs as a GPU PBR draw, and the readback byte must match its UNORM
    // clamp within +-1 (R102 fog oracle technique). Runs LAST in run() - every
    // pre-existing leg-4 assert above stays byte-identical. LIGHT BUNDLING
    // (deviation W6): the GPU lane uses the per-draw light uniform for BOTH
    // kernel roles (direction normalized, color RAW - fb_draw_mesh_3d_sw_pbr's
    // call shape), so the oracle passes light_color = the same light vector.
    // The PBR albedo comes from the material knob (NOT the atlas - deviation
    // W3), so the oracle's base color is the exact f32 value with no u8
    // quantization layer. Scene: the near cube's FRONT face at the center pixel
    // (normal +Z, camera at the origin looking -Z, view = identity so the
    // analytic pixel->world mapping x = ndc_x*d*a/f holds with d = 1.5, the
    // front face's view distance).
    if !niubee.host.hd_shadow_available() {
        dbg("hdcheck: r107 shadow bit missing (all-lit reset)")
        return 1u8
    }
    // Reset the shadow map all-lit (the scene's earlier shadow render would
    // otherwise modulate the parity draws): a successful set clears the live
    // target to 1.0 - the documented invalidation policy.
    let r7dl = Vec.new<f32>()
    r7dl.push(niubee.host.HD_SHADOW_LIGHT_DEF_X)
    r7dl.push(niubee.host.HD_SHADOW_LIGHT_DEF_Y)
    r7dl.push(niubee.host.HD_SHADOW_LIGHT_DEF_Z)
    if !niubee.host.hd_shadow_set_light(r7dl.view_of()) {
        dbg("hdcheck: r107 all-lit reset refused")
        return 1u8
    }
    if !niubee.host.hd_set_material_pbr(1) {
        dbg("hdcheck: r107 PBR enable refused")
        return 1u8
    }
    let r7npx = niubee.host.NiubeeHost.nh_pixel_bytes()
    let r7f = 1.0f32 / std.f32.tan(1.0471976f32 * 0.5f32)
    // Probe pixel (32,32): NDC (1/64, -1/64); front face plane z = -1.5, so
    // w = 1.5 and the world position is (ndc_x*1.5*a/f, ndc_y*1.5*a/f, -1.5)
    // with a = 1.0 (the scene's aspect). V = normalize(eye - P), eye = origin.
    let r7ndx = 2.0f32 * 32.5f32 / 64.0f32 - 1.0f32
    let r7ndy = 1.0f32 - 2.0f32 * 32.5f32 / 64.0f32
    let r7pxw = r7ndx * 1.5f32 * 1.0f32 / r7f
    let r7pyw = r7ndy * 1.5f32 * 1.0f32 / r7f
    let r7v = niubee.runtime.v3_norm(niubee.runtime.v3(0.0f32 - r7pxw, 0.0f32 - r7pyw, 1.5f32))
    let r7n = niubee.runtime.v3(0.0f32, 0.0f32, 1.0f32)
    let r7alb = niubee.runtime.v3(0.7f32, 0.2f32, 0.4f32)
    let r7ld = niubee.runtime.v3_norm(niubee.runtime.v3(0.5f32, 0.8f32, 0.3f32))
    let r7ms: [f32; 3] = [0.0f32, 0.5f32, 1.0f32]
    let r7rs: [f32; 3] = [0.5f32, 0.5f32, 0.3f32]
    let r7inform = 0u64
    let r7i = 0u64
    while r7i < 3u64 {
        let r7m = r7ms[r7i]
        let r7r = r7rs[r7i]
        if !niubee.host.hd_set_material(0.7f32, 0.2f32, 0.4f32, r7m, r7r) {
            dbg("hdcheck: r107 set_material refused at point ${r7i}")
            return 1u8
        }
        // Single-mesh draw: the near cube (stream sub-range 0), ambient 0
        // (bare-kernel isolation), clear_first = 1.
        if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 1u64, vpv.view_of(), lv.view_of(), 0.0f32, 1) {
            dbg("hdcheck: r107 draw refused at point ${r7i}")
            return 1u8
        }
        if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
            dbg("hdcheck: r107 composite failed at point ${r7i}")
            return 1u8
        }
        let r7buf = Vec.filled<u8>(r7npx, 0u8)
        niubee.host.NiubeeHost.nh_copy_pixels(mut r7buf)
        let r7gi = (32u64 * 64u64 + 32u64) * 4u64
        let r7gr = r7buf[r7gi + 2u64]
        let r7gg = r7buf[r7gi + 1u64]
        let r7gb = r7buf[r7gi]
        // The engine's OWN kernel: bundled light (dir = color = the same
        // normalized vector the draw passed), ambient 0 -> expected = clamp01(lit).
        let r7lit = niubee.runtime.pbr_shade(r7alb, r7n, r7v, r7ld, r7ld, r7m, r7r)
        let r7er = r107_clamp01(r7lit.x) * 255.0f32
        let r7eg = r107_clamp01(r7lit.y) * 255.0f32
        let r7eb = r107_clamp01(r7lit.z) * 255.0f32
        let r7dr = if r7gr.to_f32() > r7er { r7gr.to_f32() - r7er } else { r7er - r7gr.to_f32() }
        let r7dg = if r7gg.to_f32() > r7eg { r7gg.to_f32() - r7eg } else { r7eg - r7gg.to_f32() }
        let r7db = if r7gb.to_f32() > r7eb { r7gb.to_f32() - r7eb } else { r7eb - r7gb.to_f32() }
        dbg("[hdcheck-blood] r107 parity m=${r7m} r=${r7r} gpu=(${r7gr},${r7gg},${r7gb}) cpu=(${r7er},${r7eg},${r7eb})")
        if r7dr > 1.0f32 || r7dg > 1.0f32 || r7db > 1.0f32 {
            dbg("hdcheck: r107 parity broken at m=${r7m} r=${r7r} (d=${r7dr},${r7dg},${r7db})")
            return 1u8
        }
        if (r7gr != 0u8 && r7gr != 255u8) || (r7gg != 0u8 && r7gg != 255u8) || (r7gb != 0u8 && r7gb != 255u8) {
            r7inform = r7inform + 1u64
        }
        r7i = r7i + 1u64
    }
    if r7inform == 0u64 {
        dbg("hdcheck: r107 parity vacuous (no informative probes)")
        return 1u8
    }
    if !niubee.host.hd_set_material_pbr(0) {
        dbg("hdcheck: r107 PBR restore refused")
        return 1u8
    }
    dbg("[hdcheck-blood] r107 cross-lane PBR parity green (engine-own pbr_shade oracle, informative=${r7inform}/3)")
    // ---- Round 108 MULTI-LIGHT SHADOW SLOTS (runs LAST - neutrality) --------
    // The slot-1 witness through the hd_ wrapper chain: configure slot 1's
    // light (the K-section rational tilt L1 = normalize(1,0,1)), render the
    // SAME cube scene into slot 1's map, read it back with the L1-parameterized
    // oracle (the K-section basis pattern above), prove per-slot independence
    // (changing slot 0 leaves slot 1's recorded content untouched), refuse
    // invalid slots closed, and witness the shared-resolution rebuild count per
    // slot. CAP-BIT DECISION: no new capability bit (slot 1 adds no resource/
    // usage/pipeline SHAPE) - hd_shadow_available gates every entry here.
    let mlL1 = niubee.runtime.v3_norm(niubee.runtime.v3(1.0f32, 0.0f32, 1.0f32))
    let mld = Vec.new<f32>()
    mld.push(mlL1.x)
    mld.push(mlL1.y)
    mld.push(mlL1.z)
    if !niubee.host.hd_shadow_set_light_at(mld.view_of(), 1) {
        dbg("hdcheck: r108 set slot 1 light refused")
        return 1u8
    }
    // Invalid-slot refusals (local gate; the C-side authoritative check mirrors).
    if niubee.host.hd_shadow_set_light_at(mld.view_of(), 2) {
        dbg("hdcheck: r108 slot 2 light expected refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_light_at(mld.view_of(), -1) {
        dbg("hdcheck: r108 slot -1 light expected refused")
        return 1u8
    }
    if niubee.host.hd_shadow_render_at(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1, 2) {
        dbg("hdcheck: r108 slot 2 render expected refused")
        return 1u8
    }
    // Render the scene into slot 1's map (lazy creation within the entry).
    if !niubee.host.hd_shadow_render_at(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1, 1) {
        dbg("hdcheck: r108 slot 1 shadow render refused")
        return 1u8
    }
    let sdb = Vec.filled<f32>(sres2, 0.0f32)
    let nsdb = niubee.host.hd_shadow_readback_at(mut sdb, sres2, 1)
    if nsdb != sres2.to_i32() {
        dbg("hdcheck: r108 slot 1 readback broken nsdb=${nsdb}")
        return 1u8
    }
    // L1 oracle (the K-section basis pattern). SURFACE-POINT DISCIPLINE (the
    // first run caught the naive version): the occ cube is VOLUMETRIC - the
    // depth buffer records the NEAREST surface along each light ray, so the
    // oracle probe must sit ON the light-facing surface, not at the cube
    // center (the center's ray exits through the +x/+z EDGE at (1.6,1.3,-2.7),
    // depth ~0.5243 - the first run measured exactly that against a center
    // oracle of 0.5376 and failed, correctly). The probe here is the +z-face
    // point (1.3,1.3,-2.7) (on the cube's z=-2.7 face, front-facing under L1:
    // dot((0,0,1), L1) > 0), and the shadow center is the far cube's front-face
    // point (0.5,1.3,-3.5) sharing the SAME light ray (the ray from (0.5,1.3,
    // -3.5) toward L1 crosses z=-2.7 at x=1.3 - the probe point - EXACT by
    // design); structural identity + ordering + bounds + recorded-texel
    // non-triviality follow.
    let mse = niubee.runtime.v3_scale(mlL1, 24.0f32)
    let msf = niubee.runtime.v3_scale(mlL1, -1.0f32)
    let mss = niubee.runtime.v3_norm(niubee.runtime.v3_cross(msf, niubee.runtime.v3(0.0f32, 1.0f32, 0.0f32)))
    let msu = niubee.runtime.v3_cross(mss, msf)
    let mt_occ = sh_texel(mlL1, mse, mss, msu, niubee.runtime.v3(1.3f32, 1.3f32, -2.7f32))
    let mt_shc = sh_texel(mlL1, mse, mss, msu, niubee.runtime.v3(0.5f32, 1.3f32, -3.5f32))
    let me_occ = sh_depth(mlL1, niubee.runtime.v3(1.3f32, 1.3f32, -2.7f32))
    let me_recv = sh_depth(mlL1, niubee.runtime.v3(0.5f32, 1.3f32, -3.5f32))
    let mr_occ = sdb[mt_occ]
    let mr_shc = sdb[mt_shc]
    dbg("[hdcheck-blood] r108 slot1 occ=${mr_occ} want=${me_occ} recv=${mr_shc} want_recv_own=${me_recv}")
    if mt_shc != mt_occ {
        dbg("hdcheck: r108 texel identity broken t_shc=${mt_shc} t_occ=${mt_occ}")
        return 1u8
    }
    let docc = if mr_occ > me_occ { mr_occ - me_occ } else { me_occ - mr_occ }
    if docc > 0.002f32 {
        dbg("hdcheck: r108 occluder depth off oracle r=${mr_occ} want=${me_occ}")
        return 1u8
    }
    if mr_shc >= me_recv {
        dbg("hdcheck: r108 shadow ordering broken r_shc=${mr_shc} recv_own=${me_recv}")
        return 1u8
    }
    if mr_shc <= 0.0f32 || mr_shc >= 1.0f32 {
        dbg("hdcheck: r108 shadow bounds broken r_shc=${mr_shc}")
        return 1u8
    }
    let rtex = 0u64
    let ri = 0u64
    while ri < sres2 {
        if sdb[ri] < 1.0f32 { rtex = rtex + 1u64 }
        ri = ri + 1u64
    }
    if rtex == 0u64 {
        dbg("hdcheck: r108 slot 1 map trivial (no recorded texels)")
        return 1u8
    }
    // PER-SLOT INDEPENDENCE: changing slot 0's light clears slot 0's map but
    // must leave slot 1's recorded content untouched (counter witness; the C
    // harness proves the element-wise direction).
    let mld0 = Vec.new<f32>()
    mld0.push(0.25f32)
    mld0.push(0.25f32)
    mld0.push(1.0f32)
    if !niubee.host.hd_shadow_set_light_at(mld0.view_of(), 0) {
        dbg("hdcheck: r108 slot 0 light restore refused")
        return 1u8
    }
    let sdc = Vec.filled<f32>(sres2, 0.0f32)
    let nsdc = niubee.host.hd_shadow_readback_at(mut sdc, sres2, 1)
    if nsdc != sres2.to_i32() {
        dbg("hdcheck: r108 slot 1 post-independence readback broken nsdc=${nsdc}")
        return 1u8
    }
    let rtexc = 0u64
    let rc = 0u64
    while rc < sres2 {
        if sdc[rc] < 1.0f32 { rtexc = rtexc + 1u64 }
        rc = rc + 1u64
    }
    if rtexc == 0u64 {
        dbg("hdcheck: r108 slot 0 change wiped slot 1 content (independence broken)")
        return 1u8
    }
    dbg("[hdcheck-blood] r108 per-slot independence ok (slot1 texels ${rtex}->${rtexc} across a slot 0 light change)")
    // Invalid-slot readback refusal (COUNT form: 0 = closed).
    let sdr2 = Vec.filled<f32>(16, 0.0f32)
    let nsdr2 = niubee.host.hd_shadow_readback_at(mut sdr2, 16, 2)
    if nsdr2 != 0 {
        dbg("hdcheck: r108 slot 2 readback expected refused nsdr2=${nsdr2}")
        return 1u8
    }
    // SHARED-RESOLUTION REBUILD through the wrapper: both slots' staging lanes
    // reset; slot 1's readback count witnesses the new extent; restore 512.
    if !niubee.host.hd_shadow_set_resolution(256) {
        dbg("hdcheck: r108 set_resolution 256 refused")
        return 1u8
    }
    let sres256b = 256u64 * 256u64
    let nsd256 = niubee.host.hd_shadow_readback_at(mut sdb, sres256b, 1)
    if nsd256 != sres256b.to_i32() {
        dbg("hdcheck: r108 slot 1 readback@256 broken nsd256=${nsd256}")
        return 1u8
    }
    if !niubee.host.hd_shadow_set_resolution(512) {
        dbg("hdcheck: r108 restore resolution 512 refused")
        return 1u8
    }
    let nsd512 = niubee.host.hd_shadow_readback_at(mut sdb, sres2, 1)
    if nsd512 != sres2.to_i32() {
        dbg("hdcheck: r108 slot 1 readback@512 restore broken nsd512=${nsd512}")
        return 1u8
    }
    dbg("[hdcheck-blood] r108 multi-light slots green (slot1 oracle + independence + refusals + rebuild counts)")
    // ---- Round 109 GPU-LANE CASCADES (runs LAST - neutrality) ------------------
    // The cascade witness through the hd_ wrapper chain: local-gate refusals
    // (the C-side authoritative checks mirror), the knob + volume configuration,
    // the cascade render of the SAME cube scene into BOTH range targets, the
    // per-range readback counts, a band-extended numeric oracle at the r108
    // surface point (the R109 surface-point discipline carries over: the probe
    // sits ON the light-facing +z face, verified under BOTH lights), the
    // whole-map clip signature (the cube scene's vd span ~[25, 28] sits ENTIRELY
    // in band 0 under this configuration - range 1's z-range [mid-band, far] =
    // [29.5987, 40] clips every cube surface, so range 1 reads all-cleared
    // 1.0), a draw through the cascade variant (variant selection + lazy bind
    // groups fail closed within the draw - the rc witness), and the restore
    // hygiene. CAP-BIT DECISION: no new capability bit (round-101..108
    // precedent) - hd_shadow_available gates every entry here. The NUMERIC
    // depth of this leg is structural + one oracle point; the exhaustive
    // per-range/seam/independence/resize proofs live in the C harness's section
    // S (this leg exercises the WRAPPER chain, mirroring every prior round's
    // division of labor).
    if !niubee.host.hd_shadow_available() {
        dbg("hdcheck: r109 shadow bit missing")
        return 1u8
    }
    // Local-gate refusals (fail closed BEFORE FFI; the C side re-validates).
    if niubee.host.hd_shadow_set_cascade(2, 0.75f32) {
        dbg("hdcheck: r109 enabled 2 expected refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_cascade(1, -0.1f32) {
        dbg("hdcheck: r109 blend -0.1 expected refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_cascade(1, 1.1f32) {
        dbg("hdcheck: r109 blend 1.1 expected refused")
        return 1u8
    }
    if niubee.host.hd_shadow_set_cascade_at(1, 0.75f32, 2) {
        dbg("hdcheck: r109 slot 2 cascade expected refused")
        return 1u8
    }
    if niubee.host.hd_shadow_cascade_render_at(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1, 2) {
        dbg("hdcheck: r109 slot 2 cascade render expected refused")
        return 1u8
    }
    let r9rb = Vec.filled<f32>(16, 0.0f32)
    if niubee.host.hd_shadow_cascade_readback(mut r9rb, 16, 2) != 0 {
        dbg("hdcheck: r109 range 2 readback expected refused (COUNT form 0)")
        return 1u8
    }
    if niubee.host.hd_shadow_cascade_readback_at(mut r9rb, 16, 2, 0) != 0 {
        dbg("hdcheck: r109 slot 2 readback expected refused (COUNT form 0)")
        return 1u8
    }
    if niubee.host.hd_shadow_cascade_readback(mut r9rb, 0, 0) != 0 {
        dbg("hdcheck: r109 zero-length readback expected refused")
        return 1u8
    }
    // Configuration: volume half 8 / near 8 / far 64 with cascade ON at blend
    // 0.0 (the uniform-split extreme - mid = 36, band half-width 1.4, band_lo
    // = 34.6). WHY THIS CONFIG: the cube scene's far cube (center (0,0,-6) hs
    // 2.5) reaches view distance ~33.19 at its (-2.5,-2.5,-8.5) corner, so the
    // (22,40)/blend-0.75 config's boundary (band_lo 29.60) CUTS THROUGH the
    // scene - the first run's range-1 readback measured 4704 non-cleared texels
    // (the far cube's back region recording there, correctly). Under THIS
    // config the scene's vd span ~[25.2, 33.2] sits ENTIRELY in band 0 (margin
    // 1.4) and range 1 reads all-cleared - the clean whole-map clip signature
    // below. The mixed-blend formula (blend 0.75, boundary-cutting scene, seam
    // scans) is exercised exhaustively by the C harness's section S; this leg
    // exercises the WRAPPER chain with the maximum-margin config.
    if !niubee.host.hd_shadow_set_volume(niubee.host.HD_SHADOW_ORTHO_HALF_DEF, 8.0f32, 64.0f32) {
        dbg("hdcheck: r109 set volume refused")
        return 1u8
    }
    if !niubee.host.hd_shadow_set_cascade(1, 0.0f32) {
        dbg("hdcheck: r109 cascade enable refused")
        return 1u8
    }
    // Render the cube scene into BOTH range targets.
    if !niubee.host.hd_shadow_cascade_render(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, 1) {
        dbg("hdcheck: r109 cascade render refused")
        return 1u8
    }
    // Range 0: count + non-trivial content (the cube's vd span ~[25.2, 33.2]
    // sits in band 0's [8, mid+band] = [8, 37.4]).
    let r9b0 = Vec.filled<f32>(sres2, 0.0f32)
    let r9n0 = niubee.host.hd_shadow_cascade_readback(mut r9b0, sres2, 0)
    if r9n0 != sres2.to_i32() {
        dbg("hdcheck: r109 range 0 readback broken r9n0=${r9n0}")
        return 1u8
    }
    let r9tex0 = 0u64
    let r9i = 0u64
    while r9i < sres2 {
        if r9b0[r9i] < 1.0f32 { r9tex0 = r9tex0 + 1u64 }
        r9i = r9i + 1u64
    }
    if r9tex0 == 0u64 {
        dbg("hdcheck: r109 range 0 map trivial (no recorded texels)")
        return 1u8
    }
    // Range 1: count + the WHOLE-MAP CLIP SIGNATURE (every cube surface clips
    // out of range 1's z-range [34.6, 64] - the map reads all-cleared 1.0
    // exactly; the first run's 4704-texel failure under the boundary-cutting
    // config is documented above).
    let r9b1 = Vec.filled<f32>(sres2, 0.0f32)
    let r9n1 = niubee.host.hd_shadow_cascade_readback(mut r9b1, sres2, 1)
    if r9n1 != sres2.to_i32() {
        dbg("hdcheck: r109 range 1 readback broken r9n1=${r9n1}")
        return 1u8
    }
    let r9non = 0u64
    let r9j = 0u64
    while r9j < sres2 {
        if r9b1[r9j] != 1.0f32 { r9non = r9non + 1u64 }
        r9j = r9j + 1u64
    }
    if r9non != 0u64 {
        dbg("hdcheck: r109 range 1 clip signature broken (${r9non} non-cleared texels)")
        return 1u8
    }
    // Band-extended numeric oracle at the r108 surface point (1.3,1.3,-2.7) -
    // ON the far cube's light-facing +z face (the R109 surface-point
    // discipline; front-facing under BOTH the default light and L1). Under the
    // DEFAULT light its view distance is 24 - dot(P, Lhat) = 25.933 (band 0);
    // range 0's band-extended mapping spans [22, mid+band] = [22, 30.3985].
    let r9Ln = niubee.runtime.v3_norm(niubee.runtime.v3(niubee.host.HD_SHADOW_LIGHT_DEF_X, niubee.host.HD_SHADOW_LIGHT_DEF_Y, niubee.host.HD_SHADOW_LIGHT_DEF_Z))
    let r9eye = niubee.runtime.v3_scale(r9Ln, 24.0f32)
    let r9f = niubee.runtime.v3_scale(r9Ln, -1.0f32)
    let r9s = niubee.runtime.v3_norm(niubee.runtime.v3_cross(r9f, niubee.runtime.v3(0.0f32, 1.0f32, 0.0f32)))
    let r9u = niubee.runtime.v3_cross(r9s, r9f)
    let r9pt = niubee.runtime.v3(1.3f32, 1.3f32, -2.7f32)
    let r9t = sh_texel(r9Ln, r9eye, r9s, r9u, r9pt)
    let r9vd = 24.0f32 - niubee.runtime.v3_dot(r9Ln, r9pt)
    // The CPU-lane formula at n=2 PARAMETERIZED by the config's blend (0.0 =
    // the uniform extreme here): mid = (1-b)*uni + b*log, endpoints exact.
    // The band half-width DERIVED the same way the C core derives it (0.05 *
    // min(span0, span1)) - no magic constant.
    let r9zn = 8.0f32
    let r9zf = 64.0f32
    let r9b = 0.0f32
    let r9smid = (1.0f32 - r9b) * (r9zn + r9zf) * 0.5f32 + r9b * r9zn * std.f32.sqrt(r9zf / r9zn)
    let r9sp0 = r9smid - r9zn
    let r9sp1 = r9zf - r9smid
    let r9band = 0.05f32 * (if r9sp0 < r9sp1 { r9sp0 } else { r9sp1 })
    let r9er = (r9vd - r9zn) / (r9smid + r9band - r9zn)
    let r9mr = r9b0[r9t]
    let r9dr = if r9mr > r9er { r9mr - r9er } else { r9er - r9mr }
    dbg("[hdcheck-blood] r109 oracle pt vd=${r9vd} got=${r9mr} want=${r9er} texels0=${r9tex0}")
    if r9dr > 0.002f32 {
        dbg("hdcheck: r109 band-extended oracle broken (d=${r9dr})")
        return 1u8
    }
    // Draw through the cascade variant (the knob selects it for slot 0's draws;
    // variant selection + lazy bind groups fail closed within the draw - the rc
    // witness; the C harness's S1/S3 pin the drawn factors exhaustively).
    if !niubee.host.hd_draw_mesh_list_at(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 3u64, vpv.view_of(), lv.view_of(), 1.0f32, 1, 0) {
        dbg("hdcheck: r109 cascade-variant draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: r109 cascade-variant draw composite failed")
        return 1u8
    }
    // Restore hygiene: knob OFF + default volume (the set clears the live maps
    // - the extended invalidation policy).
    if !niubee.host.hd_shadow_set_cascade(0, niubee.host.HD_CASCADE_BLEND_DEF) {
        dbg("hdcheck: r109 cascade restore refused")
        return 1u8
    }
    if !niubee.host.hd_shadow_set_volume(niubee.host.HD_SHADOW_ORTHO_HALF_DEF, niubee.host.HD_SHADOW_NEAR_DEF, niubee.host.HD_SHADOW_FAR_DEF) {
        dbg("hdcheck: r109 volume restore refused")
        return 1u8
    }
    dbg("[hdcheck-blood] r109 cascades green (refusals + per-range counts + clip signature + band-extended oracle + variant draw)")
    // ---- Arc C USER-EDITABLE SHADERS (runs LAST - neutrality) ----------------
    // The Blood-level chain through the hd_ wrapper: local-gate refusals
    // (empty / missing entry name / enabled outside {0,1} - mirrors the C
    // validation so bad inputs refuse without an FFI crossing), then the valid
    // normal-debug shader registered + enabled -> the near cube's FRONT-face
    // center pixel reads the EXACT normal-debug bytes (the face normal is
    // (0,0,1) toward the origin camera -> fs_user outputs vec4f(0,0,1,1) ->
    // BGRA (255,0,0,255) - all-integral UNORM, no tolerance needed), proving
    // the full chain Blood -> FFI -> gated compile -> user pipeline variant ->
    // readback. Then the NEUTRALITY witness: disable + redraw must return the
    // scene byte-identically to the pre-registration Lambert snapshot (the
    // default module never recompiled). Invalid-shader fail-closed coverage
    // (rc 1 + no-mutation + latch) lives in leg 3 section U - the authoritative
    // numeric validation is C-side; this block carries the wrapper-chain
    // witness + restore hygiene.
    if niubee.host.hd_set_user_shader("") {
        dbg("hdcheck: arcC empty-source gate leaked")
        return 1u8
    }
    if niubee.host.hd_set_user_shader("no entry point declared here") {
        dbg("hdcheck: arcC missing-entry gate leaked")
        return 1u8
    }
    if niubee.host.hd_use_user_shader(2) {
        dbg("hdcheck: arcC enabled=2 gate leaked")
        return 1u8
    }
    // Pre-registration Lambert snapshot (the knob is at its DEFAULT OFF here -
    // every preceding block restored its state).
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 1u64, vpv.view_of(), lv.view_of(), 0.25f32, 1) {
        dbg("hdcheck: arcC baseline draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: arcC baseline composite failed")
        return 1u8
    }
    let arcnpx = niubee.host.NiubeeHost.nh_pixel_bytes()
    let arcbase = Vec.filled<u8>(arcnpx, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut arcbase)
    // The normal-debug fragment source (single line - WGSL whitespace is free;
    // the conventional entry name fs_user is present, satisfying the local
    // gate; the prelude supplies vs_mesh + the binding table C-side).
    let arcsrc = "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f { return vec4f(i.nrm, 1.0); }"
    if !niubee.host.hd_set_user_shader(arcsrc) {
        dbg("hdcheck: arcC set refused")
        return 1u8
    }
    if !niubee.host.hd_use_user_shader(1) {
        dbg("hdcheck: arcC enable refused")
        return 1u8
    }
    // Single-mesh draw: the near cube (stream sub-range 0), clear_first = 1.
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 1u64, vpv.view_of(), lv.view_of(), 0.25f32, 1) {
        dbg("hdcheck: arcC user draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: arcC user composite failed")
        return 1u8
    }
    let arcbuf = Vec.filled<u8>(arcnpx, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut arcbuf)
    let arcgi = (32u64 * 64u64 + 32u64) * 4u64
    let arcb = arcbuf[arcgi]         // B channel = nrm.z * 255 = 255
    let arcg = arcbuf[arcgi + 1u64]  // G channel = nrm.y * 255 = 0
    let arcr = arcbuf[arcgi + 2u64]  // R channel = nrm.x * 255 = 0
    dbg("[hdcheck-blood] arcC normal-debug center rgb=(${arcr},${arcg},${arcb}) expect (0,0,255)")
    if arcb != 255u8 || arcg != 0u8 || arcr != 0u8 {
        dbg("hdcheck: arcC normal-debug oracle broken")
        return 1u8
    }
    // Non-vacuity: the user frame must DIFFER from the Lambert snapshot
    // somewhere (the variant ran, not a stale default-lane frame).
    let arcdiff = 0u64
    let arck = 0u64
    while arck < arcnpx {
        if arcbase[arck] != arcbuf[arck] { arcdiff = arcdiff + 1u64 }
        arck = arck + 1u64
    }
    dbg("[hdcheck-blood] arcC user-vs-lambert framediff=${arcdiff}")
    if arcdiff == 0u64 {
        dbg("hdcheck: arcC user frame inert (vacuous)")
        return 1u8
    }
    // Neutrality: disable + redraw -> BYTE-IDENTICAL to the pre-registration
    // Lambert snapshot (element-wise full compare).
    if !niubee.host.hd_use_user_shader(0) {
        dbg("hdcheck: arcC disable refused")
        return 1u8
    }
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 1u64, vpv.view_of(), lv.view_of(), 0.25f32, 1) {
        dbg("hdcheck: arcC neutrality draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: arcC neutrality composite failed")
        return 1u8
    }
    let arcneu = Vec.filled<u8>(arcnpx, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut arcneu)
    let arcue_diff = 0u64
    let arceu = 0u64
    while arceu < arcnpx {
        if arcbase[arceu] != arcneu[arceu] { arcue_diff = arcue_diff + 1u64 }
        arceu = arceu + 1u64
    }
    dbg("[hdcheck-blood] arcC neutrality framediff=${arcue_diff}")
    if arcue_diff != 0u64 {
        dbg("hdcheck: arcC neutrality broken (knob-off redraw differs)")
        return 1u8
    }
    dbg("[hdcheck-blood] arcC user-shader chain green (gates + normal-debug oracle + non-vacuity + neutrality)")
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

// Round-107 PBR parity helper (throwaway workspace-local): clamp into 0..1
// (the UNORM store domain) - mirrors the C harness's q_clamp01. Pure f32;
// insertion-order evaluation, no clock => wasip1-safe.
fn r107_clamp01(v: f32) -> f32 {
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

# == leg 6: demo3d FX TRIO witnesses (R108/R109/R110 sustained-loop integration) ==
# REUSES leg 5b's fx.log (the same FX-mode run - the gate is runtime-only and
# the log is already validated by leg 5b); runs LAST per the R101+ neutrality
# convention (leg 5a's default-silence asserts above are untouched). The three
# newest GPU features (PBR / multi-light slots / cascades) each ran per-frame
# through the sustained loop; these greps pin their witnesses with non-
# triviality teeth. Witness formats (demo3d main.blood):
#   demo3d-fx: trio knobs ok (...)
#   demo3d-fx: pbr parity gpu=(R,G,B) want=(R,G,B) dmax=<milli-units> inf=<n>
#   demo3d-fx: cascade ranges r0=<n> r1=<n> diff=<n> (blend=0.0)
#   demo3d-fx: ml texels s0=<n> s1=<n> (plane=slot0 cube=slot1)
if ! grep -q "demo3d-fx: trio knobs ok" "$WORK/fx.log"; then
  echo "FAIL: leg 6 trio-knob configuration witness missing"
  exit 1
fi
# W5: PBR parity - the engine-own pbr_shade oracle inside the sustained loop.
# dmax is integer milli-units (x1000) of the max per-channel |gpu - want| byte
# delta; the assert domain is <= 1000 (the +-1-byte UNORM tolerance - Metal
# round-to-even vs the f32 expectation, the Q2a/b precedent). inf = the count
# of strictly-intermediate gpu channels (>= 1 required - no vacuous saturation).
DMAX=$(sed -n 's/.*pbr parity .* dmax=\([0-9][0-9]*\) inf=[0-9]$/\1/p' "$WORK/fx.log" | head -1)
PINF=$(sed -n 's/.*pbr parity .* inf=\([0-9]\)$/\1/p' "$WORK/fx.log" | head -1)
if [ -z "$DMAX" ] || [ "$DMAX" -gt 1000 ]; then
  echo "FAIL: leg 6 PBR-parity witness missing or broken (DMAX='$DMAX')"
  exit 1
fi
if [ -z "$PINF" ] || [ "$PINF" -lt 1 ]; then
  echo "FAIL: leg 6 PBR-parity vacuous (PINF='$PINF')"
  exit 1
fi
# W6: cascade - BOTH range maps must record geometry (texel counts > 0) and
# the two maps must genuinely differ element-wise (independent z-bands). The
# measured structural identities (r0 == r1 by point symmetry; diff == the full
# footprint) are documented in the header, not asserted here - the assertions
# are the non-triviality teeth.
CR0=$(sed -n 's/.*cascade ranges r0=\([0-9][0-9]*\) r1=[0-9][0-9]* diff=[0-9][0-9]* .*/\1/p' "$WORK/fx.log" | head -1)
CR1=$(sed -n 's/.*cascade ranges r0=[0-9][0-9]* r1=\([0-9][0-9]*\) diff=[0-9][0-9]* .*/\1/p' "$WORK/fx.log" | head -1)
CDF=$(sed -n 's/.*cascade ranges r0=[0-9][0-9]* r1=[0-9][0-9]* diff=\([0-9][0-9]*\) .*/\1/p' "$WORK/fx.log" | head -1)
if [ -z "$CR0" ] || [ "$CR0" -le 0 ]; then
  echo "FAIL: leg 6 cascade range-0 texel witness missing or trivial (CR0='$CR0')"
  exit 1
fi
if [ -z "$CR1" ] || [ "$CR1" -le 0 ]; then
  echo "FAIL: leg 6 cascade range-1 texel witness missing or trivial (CR1='$CR1')"
  exit 1
fi
if [ -z "$CDF" ] || [ "$CDF" -le 0 ]; then
  echo "FAIL: leg 6 cascade map-difference witness missing or zero (CDF='$CDF')"
  exit 1
fi
# W7: multi-light - BOTH slots' maps must record geometry (per-slot staging
# lanes), AND slot 0's count must EQUAL leg 5b's W1 count EXACTLY (the
# stability witness: slot 0's main texture was rendered by R106's pass and
# untouched by the appended passes A/B - any disturbance shows up as a count
# change here; STEX comes from leg 5b's parse above).
MS0=$(sed -n 's/.*ml texels s0=\([0-9][0-9]*\) s1=[0-9][0-9]* .*/\1/p' "$WORK/fx.log" | head -1)
MS1=$(sed -n 's/.*ml texels s0=[0-9][0-9]* s1=\([0-9][0-9]*\) .*/\1/p' "$WORK/fx.log" | head -1)
if [ -z "$MS0" ] || [ "$MS0" -le 0 ]; then
  echo "FAIL: leg 6 multi-light slot-0 texel witness missing or trivial (MS0='$MS0')"
  exit 1
fi
if [ -z "$MS1" ] || [ "$MS1" -le 0 ]; then
  echo "FAIL: leg 6 multi-light slot-1 texel witness missing or trivial (MS1='$MS1')"
  exit 1
fi
if [ "$MS0" -ne "$STEX" ]; then
  echo "FAIL: leg 6 slot-0 stability broken (W7 s0=$MS0 != W1 texels=$STEX - the appended passes disturbed the R106 lane)"
  exit 1
fi
echo "leg 6 ok: trio witnesses (pbr-dmax=$DMAX inf=$PINF casc-r0=$CR0 r1=$CR1 diff=$CDF ml-s0=$MS0 s1=$MS1 stable=$([ "$MS0" -eq "$STEX" ] && echo yes || echo no))"

echo "host-depth-check: all legs green (native $OS)"
