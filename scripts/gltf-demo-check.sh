#!/bin/sh
# Headless contract check for the glTF import demo (Arc A): builds twice
# (native + wasip1 dual, skin/nav/rb-demo precedent) and requires the
# in-binary assertions - import shape (4 nodes / 3 mesh records / 2
# materials from the embedded GLB), apex-vertex world-position witness,
# apex-ink + mirror-clear orientation pixels, bright/dark normal-direction
# shading pair, red/green UV-routed atlas regions, ink presence, double-import
# element-wise determinism, double-render BMP byte determinism - PLUS the
# cross-leg byte-identity contract: both legs emit the raw BMP bytes as a hex
# line ([gd] hex=...) and this script compares those payloads literally -
# byte identity across targets with no hash fold in the equality claim. The
# native leg additionally writes the BMP artifact (must exist and match the
# binary-declared byte count) and pins its hex payload length against that
# count. Leg outputs land in files under $WORK (the ~750 KB hex payload would
# SIGPIPE-noise the greps through a command-substitution pipe).
# Exits non-zero on any mismatch.
#
# TEXTURE-PIPELINE WITNESSES (Arc A deepening): the GD2 textured scene's
# baseColorTexture PNG decodes at import time; T1 tex-import (shape), T2
# texels (analytic texel agreement), T3 tex-quads (rendered quadrant colors
# at projected UV positions), T4 tex-differs (textured vs uniform-gray atlas
# render byte-differ) - grepped on BOTH legs. The textured scene's BMP
# travels as [gd] hex2=... for the same cross-leg byte-identity contract.
#
# SKIN+ANIMATION WITNESSES (Arc A deepening part 2): the GD3 skinned arm
# GLB imports with its skeleton + animation intact; S1 skin-bind (bind-pose
# identity at t=0, exact vertex positions), S2 tip1-exact (t=1 endpoint
# oracle, exact), S3 skin-motion (tip-region ink swap across rendered frames
# t=0/t=1 AND differing region pixel counts) + skin-mid (45-degree mid-time
# sweep ink probe), S4 skin-det (re-render byte-identical; t=0 differs from
# t=1) - grepped on BOTH legs. The skinned scene's BMP travels as
# [gd] hex3=... for the same cross-leg byte-identity contract.
#
# MORPH-TARGET WITNESSES (Arc A deepening part 3): the GD4 morph cube GLB
# imports with its two targets + weights-channel animation intact; M1
# morph-import (shape), M2a morph-weights (sampled (0,0)->(1,1) at the
# pinned times), M2b morph-bind/tip1-exact (t=0 base corner + t=1 spire
# corner at oracle positions, element-wise exact), M3 morph-motion (tip
# region CLEAR->INKED across frames AND base-region count change; the
# shell below additionally asserts the arithmetic: tip@t0 == 0, tip@t1 > 0,
# base@t0 > 0, base@t1 != base@t0), M4 morph-det (re-render byte-identical;
# t=0 differs from t=1) - grepped on BOTH legs. The morphed scene's BMP
# travels as [gd] hex4=... for the same cross-leg byte-identity contract.
#
# CURATED-KHR-EXTENSION WITNESSES (Arc A deepening part 4): the GD5 scene
# GLB carries KHR_texture_transform {offset [0.5,0]} (rotation absent ->
# pure f32 bake) + emissive-strength + unlit materials; X1 khr-import
# (shape), X2 khr-uvbake (baked corner UVs element-wise exact), X3 khr-shift
# (screen-TL GREEN / screen-BL YELLOW vs the control's RED/BLUE + the
# untransformed GD2 control render byte-differs), X4 khr-emissive (factor x
# strength exact, import-level), X5 khr-unlit (flag stored + reported) -
# grepped on BOTH legs. R131 part 7 adds X6 khr-rot-uvbake (rotation-only
# quad baked corner UVs element-wise exact vs the VERIFIED-convention oracle)
# and X7 khr-rot-pix (isolated-pass pixel probe: rotation pi/2 + offset [0,1]
# sends three probes to atlas BL/TL/BR while the untransformed control GLB
# renders RED/GREEN/BLUE at the same probes; the two renders byte-differ) -
# grepped on BOTH legs. The KHR scene's BMP travels as [gd] hex5=... for the
# same cross-leg byte-identity contract.
#
# CUBICSPLINE WITNESSES (Arc A deepening part 5): the GD6 cube GLB imports
# with its CUBICSPLINE sampler flagged (C1 cubic-import); at t=0.5 the
# animated corner lands at the numpy-f32 oracle position EXACTLY while the
# LINEAR-twin corner position stays absent (C2 cubic-mid - the interpolation
# genuinely differs from LINEAR at the pinned midtime); the t=0 top-face-
# center region's ink count CHANGES across frames t=0/t=1 (C3a cubic-motion,
# shell-side arithmetic: rc0 > 0 && rc0 != rc1) AND the cubic t=0.5 render
# BYTE-DIFFERS from the LINEAR-twin t=0.5 render (C3b cubic-lindiff);
# re-render byte-identical + t=0 != t=1 (C4 cubic-det) - grepped on BOTH
# legs. The cubic scene's BMP (t=1 endpoint frame) travels as [gd] hex6=...
# for the same cross-leg byte-identity contract.
#
# PART-8 WITNESSES (Arc A deepening part 8): the GD7 slot scene imports with
# all four non-baseColor slots resolved (V1 shape, V2 fields element-wise
# exact vs the generator oracle, V3 cross-slot image dedup - 5 references over
# 4 unique images, V4 stored-but-unhonored GLTF_R_SLOT_*_STORED reports); a
# malformed slot reference refuses fail-closed (V5, exact code + empty
# payloads incl. mat_slots). The sparse strictly-increasing enforcement (the
# part-5 leniency gap CLOSED) gets V6 (decreasing/duplicate refuse
# GLTF_E_SPARSE) + V7 (the increasing-with-gap pair imports element-wise
# identical to its dense twin). IMPORT-LEVEL ONLY - no render path honors a
# slot yet (the unlit precedent: data, not behavior), so there is NO pixel leg
# and NO new BMP hex line; the contract lines print from the SHARED gd_core,
# so both legs emit them identically and are grepped on BOTH legs below.
#
# PART-9 MATERIAL-LANE WITNESSES (Arc A deepening part 9): the GD8 six-material
# scene renders through the MATERIAL-AWARE sw3d entries (fb_draw_mesh_3d_sw_mat
# / fb_draw_mesh_3d_sw_pbr_mat) - the stored-but-unhonored import knobs land as
# behavior: M-a mat-tex (albedo x texture through the material lane with the
# import-time-baked UV transform: screen-TL GREEN / screen-BL YELLOW, the X3
# expectations; the 8x8 solid texture proves the explicit-dimension sampler),
# M-b mat-factor (factor x texture pixel EXACT vs the numpy-f32 oracle),
# M-c mat-emissive (stored emission = factor x strength EXACT + rendered pixel
# equals the lit+emission oracle + the zero-emission override proves the
# addition per channel), M-d mat-unlit (flat-albedo oracle pixel + second-light
# window BYTE-identity on the unlit quad while a lit quad's window differs +
# the unlit-off override changes the bytes), M-e mat-pbr (metal vs dielectric
# byte-differ through the GGX entry), M-f mat-det (double render byte-identical)
# - grepped on BOTH legs. The material scene's BMP travels as [gd] hex7=... for
# the same cross-leg byte-identity contract.
#
# PART-10 RENDERING-FIDELITY WITNESSES (Arc A deepening part 10): the GD9
# fidelity scene witnesses the sw3d lane's two closed gaps. F-a fid-distort:
# the tilted stripe quad renders in an ISOLATED pass under a hand-crafted
# DYADIC vp (bit-exact generator oracle); two pinned pixels are where the
# AFFINE tree (pre-part-10) lands on a DIFFERENT stripe texel than the
# PERSPECTIVE-CORRECT tree - the binary pins the perspective oracle bytes and
# prints the affine-would tuple; THIS SCRIPT re-derives the inequality
# shell-side (want != aff per probe - dropping the w-correction fires it).
# F-b fid-alpha: the translucent gray quad (baseColorFactor alpha 0.5, unlit)
# blends src-over onto the clear color to the oracle (71,72,76 over (16,18,26))
# while the OPAQUE TWIN (identical factors, alpha 1.0) renders (127,127,127) -
# the pair proves albedo_a is CONSUMED. F-c fid-det: double render byte-
# identical - grepped on BOTH legs. The fidelity scene's BMP travels as
# [gd] hex8=... for the same cross-leg byte-identity contract.
#
# GPU LEG (third build, native-only): gltf.demo.gpu.main uploads the decoded
# pixels through nh_upload_atlas, draws through the host 3D mesh lane (which
# samples the uploaded texture per-fragment), composites and reads the
# framebuffer back - [gdg] quads=true proves pixel bytes crossed the FFI and
# reached the GPU-sampled render. Host verification lives HERE (check script),
# never in Blood tests (dyld/GPU-less CI rule); the leg runs through
# scripts/with-wgpu.sh (the package now links wgpu-native via niubee.host).
# ROUND-134 EXTENSION (the import arc's GPU-lane crossover): the same leg
# re-renders the imported quad through the material-aware DEFAULT fragment
# stage (fs_mesh binding 6 MatU) under exact-oracle lighting - mat-degenerate
# (default-state raw-texel bytes), mat-bridge (the IMPORTED material record
# crosses the setter family, byte-identical), mat-albedo (factor x texture,
# four exact quadrant probes), mat-emissive (addition oracle + zero-inert
# override), mat-unlit (flat oracle + light-direction invariance +
# flag-consumed control), mat-det (twin-render identity). The standing [gdg]
# lines stay BYTE-IDENTICAL (measured diff against the pre-change capture).
# ROUND-135 EXTENSION (the import arc's GPU material completion): the same
# leg renders a TRANSLUCENT GLB (GDG_T_SCENE_GLB - embedded in gpu_main.blood,
# factors-only baseColorFactor [1,1,1,0.5], the SAME quad geometry/UVs as GD2)
# through the transparent pipeline variant (blend state SrcAlpha/OneMinusSrcAlpha/
# Add + depth-write OFF): mat-alpha-bg (the flat (100,100,100) emission canvas),
# mat-alpha-import (shape + the imported alpha factor oracle), mat-alpha-oracle
# (four exact quadrant probes: 0.5*texel + 0.5*canvas - every expected byte an
# INTEGER result), mat-alpha-opaque (alpha=1.0 takes the OPAQUE path:
# byte-identical to the degenerate raw-texel frame), mat-alpha-det (twin-render
# identity), mat-alpha-refuse (NaN/+inf rc 1 + no-mutation redraw identity),
# and mat-mr (the PBR metallic/roughness crossover: binary-ignore framediff 0 +
# PBR-consumes framediff > 0). The new greps below are ADDITIVE; ALL standing
# [gdg] lines stay BYTE-IDENTICAL (measured subsequence check).
# ARC-C-PART-13 EXTENSION (the import arc's top remaining item - GPU sampler
# application): the same leg renders two embedded witness GLBs (GDG_RP /
# GDG_MIRROR - the GD2 quad geometry with UVs spanning u in [0,1.5] / [-1.5,0]
# and a 64x64 quadrant texture at 256-aligned bytesPerRow) through the
# per-texture sampler setters: sam-import/sam-mirror-import (shape), sam-enums
# (the declared glTF sampler enums ride the GltfTex records verbatim),
# sam-neutral (the explicit CLAMP+LINEAR bridge == today's fixed-convention
# frame BYTE-IDENTICALLY + determinism under the bridge), sam-repeat (REPEAT
# wrap at the u>1 probe + the CLAMP control teeth), sam-filter (NEAREST-vs-
# LINEAR framediff > 0, shell-side re-derived), sam-mirror (MIRRORED_REPEAT
# triangle-wave pair + the REPEAT swap-control teeth), sam-det (twin-render
# identity), sam-refuse (kind battery + unknown-enum fail-safe acceptance +
# the clear cycle restoring the default frame byte-identically). The new
# greps below are ADDITIVE; ALL standing [gdg] lines stay BYTE-IDENTICAL
# (measured diff against the pre-change capture: 53/53 lines).
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building gltf.demo ..."
blood build gltf.demo.main --dev -o "$WORK/gltf-demo"

sh scripts/with-wgpu.sh "$WORK/gltf-demo" "$WORK" > "$WORK/native.out"
grep -v "^\[gd\] hex" "$WORK/native.out" || true
grep -q "\[gd\] checks green" "$WORK/native.out" || { echo "FAIL: gltf-demo checks not green"; exit 1; }
grep -q "\[gd\] bmp=written" "$WORK/native.out" || { echo "FAIL: BMP export missing"; exit 1; }
grep -q "\[gd\] import-ok=true nodes=4/4 meshes=3/3 mats=2/2" "$WORK/native.out" || { echo "FAIL: import shape witness"; exit 1; }
grep -q "\[gd\] apex-found=true" "$WORK/native.out" || { echo "FAIL: apex world-position witness"; exit 1; }
grep -q "\[gd\] apex-ink=true mirror-clear=true" "$WORK/native.out" || { echo "FAIL: apex orientation pixels"; exit 1; }
grep -q "\[gd\] bright-dark=true" "$WORK/native.out" || { echo "FAIL: normal-direction shading pair"; exit 1; }
grep -q "\[gd\] red-green=true" "$WORK/native.out" || { echo "FAIL: UV-routed color regions"; exit 1; }
grep -q "ink-ok=true" "$WORK/native.out" || { echo "FAIL: ink presence"; exit 1; }
grep -q "\[gd\] determinism=true" "$WORK/native.out" || { echo "FAIL: import determinism"; exit 1; }
grep -q "\[gd\] bmp-determinism=true" "$WORK/native.out" || { echo "FAIL: BMP byte determinism"; exit 1; }
test -s "$WORK/gltf_demo.bmp" || { echo "FAIL: gltf_demo.bmp missing"; exit 1; }
NB=$(sed -n 's/^\[gd\] bmp-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB" ] || { echo "FAIL: native bmp-bytes line missing"; exit 1; }
FS=$(wc -c < "$WORK/gltf_demo.bmp" | tr -d ' ')
[ "$FS" = "$NB" ] || { echo "FAIL: bmp file size $FS != declared $NB"; exit 1; }
# ---- texture-pipeline witnesses (T1-T4, native leg) ----
grep -q "\[gd\] tex-import=true nodes=1/1 meshes=1/1 mats=1/1 texs=1/1" "$WORK/native.out" || { echo "FAIL: texture import shape"; exit 1; }
grep -q "\[gd\] texels=true dims=256x256" "$WORK/native.out" || { echo "FAIL: decoded texel oracle"; exit 1; }
grep -q "\[gd\] tex-quads=true" "$WORK/native.out" || { echo "FAIL: rendered quadrant colors"; exit 1; }
grep -q "\[gd\] tex-differs=true" "$WORK/native.out" || { echo "FAIL: textured-vs-untextured difference"; exit 1; }
grep -q "\[gd\] bmp2=written" "$WORK/native.out" || { echo "FAIL: textured BMP export missing"; exit 1; }
test -s "$WORK/gltf_demo_tex.bmp" || { echo "FAIL: gltf_demo_tex.bmp missing"; exit 1; }
NB2=$(sed -n 's/^\[gd\] bmp2-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB2" ] || { echo "FAIL: native bmp2-bytes line missing"; exit 1; }
FS2=$(wc -c < "$WORK/gltf_demo_tex.bmp" | tr -d ' ')
[ "$FS2" = "$NB2" ] || { echo "FAIL: tex bmp file size $FS2 != declared $NB2"; exit 1; }
# ---- skin+animation witnesses (S1-S4, native leg) ----
grep -q "\[gd\] skin-import=true nodes=3/3 meshes=1/1 skins=1/1 anims=1/1" "$WORK/native.out" || { echo "FAIL: skin import shape"; exit 1; }
grep -q "\[gd\] skin-bind=true tip1-exact=true" "$WORK/native.out" || { echo "FAIL: bind-pose identity / t=1 endpoint oracle"; exit 1; }
grep -q "\[gd\] skin-motion=true r0=(\([0-9]\+\),0) r1=(0,\([0-9]\+\))" "$WORK/native.out" || { echo "FAIL: tip-region ink swap + count difference"; exit 1; }
grep -q "\[gd\] skin-mid=true" "$WORK/native.out" || { echo "FAIL: mid-time sweep ink probe"; exit 1; }
grep -q "\[gd\] skin-det=true" "$WORK/native.out" || { echo "FAIL: skin determinism"; exit 1; }
grep -q "\[gd\] bmp3=written" "$WORK/native.out" || { echo "FAIL: skin BMP export missing"; exit 1; }
test -s "$WORK/gltf_demo_skin.bmp" || { echo "FAIL: gltf_demo_skin.bmp missing"; exit 1; }
NB3=$(sed -n 's/^\[gd\] bmp3-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB3" ] || { echo "FAIL: native bmp3-bytes line missing"; exit 1; }
FS3=$(wc -c < "$WORK/gltf_demo_skin.bmp" | tr -d ' ')
[ "$FS3" = "$NB3" ] || { echo "FAIL: skin bmp file size $FS3 != declared $NB3"; exit 1; }
# ---- morph-target witnesses (M1-M4, native leg) ----
grep -q "\[gd\] morph-import=true nodes=1/1 meshes=1/1 anims=1/1 targets=2/2" "$WORK/native.out" || { echo "FAIL: morph import shape"; exit 1; }
grep -q "\[gd\] morph-weights=true" "$WORK/native.out" || { echo "FAIL: sampled weights-channel oracle"; exit 1; }
grep -q "\[gd\] morph-bind=true tip1-exact=true" "$WORK/native.out" || { echo "FAIL: morph vertex-exact probes"; exit 1; }
grep -q "\[gd\] morph-motion=true r-base=(\([0-9]\+\),0) r-tip=(0,\([0-9]\+\))" "$WORK/native.out" || { echo "FAIL: morph tip-region ink swap"; exit 1; }
# Shell-side arithmetic on the region counts (the binary prints them; the
# swap claims are re-derived here independently of the in-binary bool):
# tip@t0 == 0, tip@t1 > 0, base@t0 > 0, base@t1 != base@t0.
MM=$(sed -nE 's/^\[gd\] morph-motion=true r-base=\(([0-9]+),([0-9]+)\) r-tip=\(([0-9]+),([0-9]+)\).*$/\1 \2 \3 \4/p' "$WORK/native.out")
[ -n "$MM" ] || { echo "FAIL: morph-motion counts line missing"; exit 1; }
set -- $MM
RB0=$1; RB1=$2; RT0=$3; RT1=$4
[ "$RT0" = "0" ] || { echo "FAIL: morph tip region not clear at t=0 ($RT0)"; exit 1; }
[ "$RT1" -gt 0 ] || { echo "FAIL: morph tip region not inked at t=1 ($RT1)"; exit 1; }
[ "$RB0" -gt 0 ] || { echo "FAIL: morph base region not inked at t=0 ($RB0)"; exit 1; }
[ "$RB1" != "$RB0" ] || { echo "FAIL: morph base region count unchanged across frames"; exit 1; }
grep -q "\[gd\] morph-det=true" "$WORK/native.out" || { echo "FAIL: morph determinism"; exit 1; }
grep -q "\[gd\] bmp4=written" "$WORK/native.out" || { echo "FAIL: morph BMP export missing"; exit 1; }
test -s "$WORK/gltf_demo_morph.bmp" || { echo "FAIL: gltf_demo_morph.bmp missing"; exit 1; }
NB4=$(sed -n 's/^\[gd\] bmp4-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB4" ] || { echo "FAIL: native bmp4-bytes line missing"; exit 1; }
FS4=$(wc -c < "$WORK/gltf_demo_morph.bmp" | tr -d ' ')
[ "$FS4" = "$NB4" ] || { echo "FAIL: morph bmp file size $FS4 != declared $NB4"; exit 1; }
# ---- curated-KHR-extension witnesses (X1-X5, native leg) ----
grep -q "\[gd\] khr-import=true nodes=1/1 meshes=1/1 mats=3/3 texs=1/1" "$WORK/native.out" || { echo "FAIL: KHR import shape"; exit 1; }
grep -q "\[gd\] khr-uvbake=true" "$WORK/native.out" || { echo "FAIL: baked corner UVs"; exit 1; }
grep -q "\[gd\] khr-shift=true" "$WORK/native.out" || { echo "FAIL: UV-transform content shift pixels"; exit 1; }
grep -q "\[gd\] khr-emissive=true" "$WORK/native.out" || { echo "FAIL: emissive strength arithmetic"; exit 1; }
grep -q "\[gd\] khr-unlit=true" "$WORK/native.out" || { echo "FAIL: unlit flag stored+reported"; exit 1; }
# R131 part 7 rotation-sign witness (X6/X7): rotation-only quad + untransformed
# control, isolated pass; X6 baked corner UVs element-wise exact vs the
# VERIFIED-convention oracle, X7 pixel-proven rotation (BLUE/RED at the probes
# vs the control's RED/GREEN) + rot-vs-control byte difference.
grep -q "\[gd\] khr-rot-import=true nodes=1/1 meshes=1/1 mats=1/1 texs=1/1" "$WORK/native.out" || { echo "FAIL: rotation witness import shape"; exit 1; }
grep -q "\[gd\] khr-rot-uvbake=true" "$WORK/native.out" || { echo "FAIL: rotation witness baked corner UVs"; exit 1; }
grep -q "\[gd\] khr-rot-pix=true" "$WORK/native.out" || { echo "FAIL: rotation witness pixel direction probe"; exit 1; }
grep -q "\[gd\] bmp5=written" "$WORK/native.out" || { echo "FAIL: KHR BMP export missing"; exit 1; }
test -s "$WORK/gltf_demo_khr.bmp" || { echo "FAIL: gltf_demo_khr.bmp missing"; exit 1; }
NB5=$(sed -n 's/^\[gd\] bmp5-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB5" ] || { echo "FAIL: native bmp5-bytes line missing"; exit 1; }
FS5=$(wc -c < "$WORK/gltf_demo_khr.bmp" | tr -d ' ')
[ "$FS5" = "$NB5" ] || { echo "FAIL: KHR bmp file size $FS5 != declared $NB5"; exit 1; }
# ---- CUBICSPLINE witnesses (C1-C4, native leg) ----
grep -q "\[gd\] cubic-import=true nodes=1/1 meshes=1/1 anims=1/1 cubic-flag=true" "$WORK/native.out" || { echo "FAIL: cubic import shape + parse acceptance"; exit 1; }
grep -q "\[gd\] cubic-mid=true" "$WORK/native.out" || { echo "FAIL: cubic mid-time corner oracle"; exit 1; }
grep -q "\[gd\] cubic-motion=true r-top=(\([0-9]\+\),\([0-9]\+\))" "$WORK/native.out" || { echo "FAIL: cubic motion region counts"; exit 1; }
# Shell-side arithmetic on the region counts (the binary prints them; the
# motion claim is re-derived here independently): rc0 > 0, rc0 != rc1.
CM=$(sed -nE 's/^\[gd\] cubic-motion=true r-top=\(([0-9]+),([0-9]+)\).*$/\1 \2/p' "$WORK/native.out")
[ -n "$CM" ] || { echo "FAIL: cubic-motion counts line missing"; exit 1; }
set -- $CM
RC0=$1; RC1=$2
[ "$RC0" -gt 0 ] || { echo "FAIL: cubic probe region not inked at t=0 ($RC0)"; exit 1; }
[ "$RC1" != "$RC0" ] || { echo "FAIL: cubic probe region count unchanged across frames"; exit 1; }
grep -q "\[gd\] cubic-lindiff=true" "$WORK/native.out" || { echo "FAIL: cubic-vs-LINEAR render difference"; exit 1; }
grep -q "\[gd\] cubic-det=true" "$WORK/native.out" || { echo "FAIL: cubic determinism"; exit 1; }
grep -q "\[gd\] bmp6=written" "$WORK/native.out" || { echo "FAIL: cubic BMP export missing"; exit 1; }
test -s "$WORK/gltf_demo_cubic.bmp" || { echo "FAIL: gltf_demo_cubic.bmp missing"; exit 1; }
NB6=$(sed -n 's/^\[gd\] bmp6-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB6" ] || { echo "FAIL: native bmp6-bytes line missing"; exit 1; }
FS6=$(wc -c < "$WORK/gltf_demo_cubic.bmp" | tr -d ' ')
[ "$FS6" = "$NB6" ] || { echo "FAIL: cubic bmp file size $FS6 != declared $NB6"; exit 1; }
# ---- PART-9 material-lane witnesses (M series, native leg) ----
# RENDER-LEVEL (unlike the part-8 import-shape precedent): the material-aware
# sw3d entries consume the imported factors; the oracle pixels are numpy-f32
# mirrors of the rasterizer tree (generator-computed, margin-asserted).
grep -q "\[gd\] mat-import=true nodes=1/1 meshes=6/6 mats=6/6 texs=2/2 matmap=true" "$WORK/native.out" || { echo "FAIL: material scene import shape + record-material map"; exit 1; }
grep -q "\[gd\] mat-tex=true" "$WORK/native.out" || { echo "FAIL: textured albedo through the material lane (baked UV transform)"; exit 1; }
grep -q "\[gd\] mat-factor=true" "$WORK/native.out" || { echo "FAIL: albedo factor x texture exact oracle"; exit 1; }
grep -q "\[gd\] mat-emissive=true store=true adds=true" "$WORK/native.out" || { echo "FAIL: emission addition (stored strength scaling + visible delta)"; exit 1; }
grep -q "\[gd\] mat-unlit=true flag-consumed=true light-inv=true lit-differs=true" "$WORK/native.out" || { echo "FAIL: unlit bypass (flat oracle + light invariance + flag consumed)"; exit 1; }
grep -q "\[gd\] mat-pbr=true" "$WORK/native.out" || { echo "FAIL: metallic/roughness consumption via the PBR entry"; exit 1; }
grep -q "\[gd\] mat-det=true" "$WORK/native.out" || { echo "FAIL: material render determinism"; exit 1; }
grep -q "\[gd\] bmp7=written" "$WORK/native.out" || { echo "FAIL: material BMP export missing"; exit 1; }
test -s "$WORK/gltf_demo_mat.bmp" || { echo "FAIL: gltf_demo_mat.bmp missing"; exit 1; }
NB7=$(sed -n 's/^\[gd\] bmp7-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB7" ] || { echo "FAIL: native bmp7-bytes line missing"; exit 1; }
FS7=$(wc -c < "$WORK/gltf_demo_mat.bmp" | tr -d ' ')
[ "$FS7" = "$NB7" ] || { echo "FAIL: mat bmp file size $FS7 != declared $NB7"; exit 1; }
# ---- PART-10 rendering-fidelity witnesses (F series, native leg) ----
# RENDER-LEVEL: perspective-correct interpolation (the distortion oracle at
# pixels where the affine tree would sample a different stripe texel) +
# alpha blending (src-over oracle + opaque-twin contrast).
grep -q "\[gd\] fid-import=true nodes=1/1 meshes=3/3 mats=3/3 texs=1/1 matmap=true" "$WORK/native.out" || { echo "FAIL: fidelity scene import shape + record-material map"; exit 1; }
grep -q "\[gd\] fid-distort=true" "$WORK/native.out" || { echo "FAIL: perspective-correct distortion oracle pixels"; exit 1; }
# Shell-side re-derivation of the discrimination proof: at EVERY pinned
# distortion probe the affine-would tuple must DIFFER from the perspective
# oracle (a lane that dropped the w-correction renders the affine bytes and
# the binary's own assert fires; this independently pins that the probes are
# discriminating at all - a non-discriminating probe pair would make the
# binary's assert vacuous).
for PRB in 0 1; do
    WNT=$(sed -nE "s/^\\[gd\\] fid-distort-probe${PRB}=\\([0-9]+,[0-9]+,[0-9]+\\) want=\\(([0-9]+),([0-9]+),([0-9]+)\\) aff=\\(.*$/\\1,\\2,\\3/p" "$WORK/native.out")
    AFF=$(sed -nE "s/^\\[gd\\] fid-distort-probe${PRB}=\\([0-9]+,[0-9]+,[0-9]+\\) want=\\([0-9]+,[0-9]+,[0-9]+\\) aff=\\(([0-9]+),([0-9]+),([0-9]+)\\)$/\\1,\\2,\\3/p" "$WORK/native.out")
    [ -n "$WNT" ] || { echo "FAIL: fid-distort-probe${PRB} want tuple missing"; exit 1; }
    [ -n "$AFF" ] || { echo "FAIL: fid-distort-probe${PRB} aff tuple missing"; exit 1; }
    [ "$WNT" != "$AFF" ] || { echo "FAIL: fid-distort-probe${PRB} not discriminating (want == aff)"; exit 1; }
done
grep -q "\[gd\] fid-alpha=true" "$WORK/native.out" || { echo "FAIL: alpha src-over blend oracle + opaque-twin contrast"; exit 1; }
grep -q "\[gd\] fid-det=true" "$WORK/native.out" || { echo "FAIL: fidelity render determinism"; exit 1; }
grep -q "\[gd\] bmp8=written" "$WORK/native.out" || { echo "FAIL: fidelity BMP export missing"; exit 1; }
test -s "$WORK/gltf_demo_fid.bmp" || { echo "FAIL: gltf_demo_fid.bmp missing"; exit 1; }
NB8=$(sed -n 's/^\[gd\] bmp8-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB8" ] || { echo "FAIL: native bmp8-bytes line missing"; exit 1; }
FS8=$(wc -c < "$WORK/gltf_demo_fid.bmp" | tr -d ' ')
[ "$FS8" = "$NB8" ] || { echo "FAIL: fid bmp file size $FS8 != declared $NB8"; exit 1; }

# wasip1 dual-build leg (skin-demo template): the import+render pipeline is
# timing-free and host-free - no std.perf/clock, no filesystem, no argv - and
# the gltf.demo.wasi.main entry links no std.sys.Fs/Env symbols at all (the
# wasip1 libc lacks the openat/unlinkat family, R74), so the minimal WASI shim
# runner (scripts/run-wasm.js, fd_write + proc_exit only) can execute it.
echo "building gltf.demo (wasm32-wasip1) ..."
blood build gltf.demo.wasi.main --target wasm32-wasip1 -o "$WORK/gltf.wasm"
node scripts/run-wasm.js "$WORK/gltf.wasm" > "$WORK/wasi.out"
grep -v "^\[gd\] hex" "$WORK/wasi.out" || true
grep -q "\[gd\] checks green" "$WORK/wasi.out" || { echo "FAIL: wasip1 leg not green"; exit 1; }
grep -q "\[gd\] bmp=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory leg marker missing"; exit 1; }
grep -q "\[gd\] import-ok=true nodes=4/4 meshes=3/3 mats=2/2" "$WORK/wasi.out" || { echo "FAIL: wasip1 import shape"; exit 1; }
grep -q "\[gd\] apex-found=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 apex witness"; exit 1; }
grep -q "\[gd\] apex-ink=true mirror-clear=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 orientation pixels"; exit 1; }
grep -q "\[gd\] bright-dark=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 shading pair"; exit 1; }
grep -q "\[gd\] red-green=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 color regions"; exit 1; }
grep -q "\[gd\] determinism=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 determinism"; exit 1; }
grep -q "\[gd\] bmp-determinism=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 BMP determinism"; exit 1; }
grep -q "\[gd\] bmp2=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory textured leg marker missing"; exit 1; }
grep -q "\[gd\] tex-import=true nodes=1/1 meshes=1/1 mats=1/1 texs=1/1" "$WORK/wasi.out" || { echo "FAIL: wasip1 texture import shape"; exit 1; }
grep -q "\[gd\] texels=true dims=256x256" "$WORK/wasi.out" || { echo "FAIL: wasip1 decoded texel oracle"; exit 1; }
grep -q "\[gd\] tex-quads=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 rendered quadrant colors"; exit 1; }
grep -q "\[gd\] tex-differs=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 textured-vs-untextured difference"; exit 1; }
grep -q "\[gd\] bmp3=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory skin leg marker missing"; exit 1; }
grep -q "\[gd\] skin-import=true nodes=3/3 meshes=1/1 skins=1/1 anims=1/1" "$WORK/wasi.out" || { echo "FAIL: wasip1 skin import shape"; exit 1; }
grep -q "\[gd\] skin-bind=true tip1-exact=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 bind/endpoint oracle"; exit 1; }
grep -q "\[gd\] skin-motion=true r0=(\([0-9]\+\),0) r1=(0,\([0-9]\+\))" "$WORK/wasi.out" || { echo "FAIL: wasip1 tip-region ink swap"; exit 1; }
grep -q "\[gd\] skin-mid=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 mid-time sweep"; exit 1; }
grep -q "\[gd\] skin-det=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 skin determinism"; exit 1; }
grep -q "\[gd\] bmp4=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory morph leg marker missing"; exit 1; }
grep -q "\[gd\] morph-import=true nodes=1/1 meshes=1/1 anims=1/1 targets=2/2" "$WORK/wasi.out" || { echo "FAIL: wasip1 morph import shape"; exit 1; }
grep -q "\[gd\] morph-weights=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 sampled weights oracle"; exit 1; }
grep -q "\[gd\] morph-bind=true tip1-exact=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 morph vertex probes"; exit 1; }
grep -q "\[gd\] morph-motion=true r-base=(\([0-9]\+\),0) r-tip=(0,\([0-9]\+\))" "$WORK/wasi.out" || { echo "FAIL: wasip1 morph tip-region ink swap"; exit 1; }
grep -q "\[gd\] morph-det=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 morph determinism"; exit 1; }
grep -q "\[gd\] bmp5=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory KHR leg marker missing"; exit 1; }
grep -q "\[gd\] khr-import=true nodes=1/1 meshes=1/1 mats=3/3 texs=1/1" "$WORK/wasi.out" || { echo "FAIL: wasip1 KHR import shape"; exit 1; }
grep -q "\[gd\] khr-uvbake=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 baked corner UVs"; exit 1; }
grep -q "\[gd\] khr-shift=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 UV-transform content shift"; exit 1; }
grep -q "\[gd\] khr-emissive=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 emissive strength arithmetic"; exit 1; }
grep -q "\[gd\] khr-unlit=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 unlit flag stored+reported"; exit 1; }
grep -q "\[gd\] khr-rot-import=true nodes=1/1 meshes=1/1 mats=1/1 texs=1/1" "$WORK/wasi.out" || { echo "FAIL: wasip1 rotation witness import shape"; exit 1; }
grep -q "\[gd\] khr-rot-uvbake=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 rotation witness baked corner UVs"; exit 1; }
grep -q "\[gd\] khr-rot-pix=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 rotation witness pixel direction probe"; exit 1; }
grep -q "\[gd\] bmp6=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory cubic leg marker missing"; exit 1; }
grep -q "\[gd\] cubic-import=true nodes=1/1 meshes=1/1 anims=1/1 cubic-flag=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 cubic import shape"; exit 1; }
grep -q "\[gd\] cubic-mid=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 cubic mid-time corner oracle"; exit 1; }
grep -q "\[gd\] cubic-motion=true r-top=(\([0-9]\+\),\([0-9]\+\))" "$WORK/wasi.out" || { echo "FAIL: wasip1 cubic motion region counts"; exit 1; }
grep -q "\[gd\] cubic-lindiff=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 cubic-vs-LINEAR render difference"; exit 1; }
grep -q "\[gd\] cubic-det=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 cubic determinism"; exit 1; }

# ---- part-9 material-lane witnesses (M series, wasip1 leg) ----
grep -q "\[gd\] mat-import=true nodes=1/1 meshes=6/6 mats=6/6 texs=2/2 matmap=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 material scene import shape"; exit 1; }
grep -q "\[gd\] mat-tex=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 textured albedo through the material lane"; exit 1; }
grep -q "\[gd\] mat-factor=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 factor x texture exact oracle"; exit 1; }
grep -q "\[gd\] mat-emissive=true store=true adds=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 emission addition"; exit 1; }
grep -q "\[gd\] mat-unlit=true flag-consumed=true light-inv=true lit-differs=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 unlit bypass"; exit 1; }
grep -q "\[gd\] mat-pbr=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 metallic/roughness consumption"; exit 1; }
grep -q "\[gd\] mat-det=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 material render determinism"; exit 1; }
grep -q "\[gd\] bmp7=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory material leg marker missing"; exit 1; }

# ---- part-10 rendering-fidelity witnesses (F series, wasip1 leg) ----
grep -q "\[gd\] fid-import=true nodes=1/1 meshes=3/3 mats=3/3 texs=1/1 matmap=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 fidelity scene import shape"; exit 1; }
grep -q "\[gd\] fid-distort=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 perspective-correct distortion oracle"; exit 1; }
for PRB in 0 1; do
    WNT=$(sed -nE "s/^\\[gd\\] fid-distort-probe${PRB}=\\([0-9]+,[0-9]+,[0-9]+\\) want=\\(([0-9]+),([0-9]+),([0-9]+)\\) aff=\\(.*$/\\1,\\2,\\3/p" "$WORK/wasi.out")
    AFF=$(sed -nE "s/^\\[gd\\] fid-distort-probe${PRB}=\\([0-9]+,[0-9]+,[0-9]+\\) want=\\([0-9]+,[0-9]+,[0-9]+\\) aff=\\(([0-9]+),([0-9]+),([0-9]+)\\)$/\\1,\\2,\\3/p" "$WORK/wasi.out")
    [ -n "$WNT" ] || { echo "FAIL: wasip1 fid-distort-probe${PRB} want tuple missing"; exit 1; }
    [ -n "$AFF" ] || { echo "FAIL: wasip1 fid-distort-probe${PRB} aff tuple missing"; exit 1; }
    [ "$WNT" != "$AFF" ] || { echo "FAIL: wasip1 fid-distort-probe${PRB} not discriminating"; exit 1; }
done
grep -q "\[gd\] fid-alpha=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 alpha blend oracle"; exit 1; }
grep -q "\[gd\] fid-det=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 fidelity determinism"; exit 1; }
grep -q "\[gd\] bmp8=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory fidelity leg marker missing"; exit 1; }

# ---- part-8 witnesses (V series, native + wasip1 legs) ----
# IMPORT-LEVEL ONLY (no render path honors a slot yet - the unlit precedent:
# data, not behavior), so these are contract lines with no pixel/BMP leg.
grep -q "\[gd\] slot-import=true nodes=1/1 meshes=1/1 mats=1/1 texs=4/4" "$WORK/native.out" || { echo "FAIL: slot import shape"; exit 1; }
grep -q "\[gd\] slot-fields=true" "$WORK/native.out" || { echo "FAIL: slot fields element-wise oracle"; exit 1; }
grep -q "\[gd\] slot-dedup=true" "$WORK/native.out" || { echo "FAIL: cross-slot image dedup"; exit 1; }
grep -q "\[gd\] slot-reports=true mr=1 nrm=1 occ=1 emi=1" "$WORK/native.out" || { echo "FAIL: stored-but-unhonored slot reports"; exit 1; }
grep -q "\[gd\] slot-reject=true err=28" "$WORK/native.out" || { echo "FAIL: malformed slot refusal"; exit 1; }
grep -q "\[gd\] sparse-monotonic dec-reject=true dup-reject=true inc-identical=true" "$WORK/native.out" || { echo "FAIL: sparse strictly-increasing enforcement"; exit 1; }
grep -q "\[gd\] slot-import=true nodes=1/1 meshes=1/1 mats=1/1 texs=4/4" "$WORK/wasi.out" || { echo "FAIL: wasip1 slot import shape"; exit 1; }
grep -q "\[gd\] slot-fields=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 slot fields oracle"; exit 1; }
grep -q "\[gd\] slot-dedup=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 cross-slot dedup"; exit 1; }
grep -q "\[gd\] slot-reports=true mr=1 nrm=1 occ=1 emi=1" "$WORK/wasi.out" || { echo "FAIL: wasip1 slot reports"; exit 1; }
grep -q "\[gd\] slot-reject=true err=28" "$WORK/wasi.out" || { echo "FAIL: wasip1 slot refusal"; exit 1; }
grep -q "\[gd\] sparse-monotonic dec-reject=true dup-reject=true inc-identical=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 sparse monotonicity enforcement"; exit 1; }

# Cross-leg byte identity: extract each leg's raw hex payload and compare
# literally (a one-byte divergence anywhere fails loudly). Also pin the
# native hex payload length against the binary-declared BMP byte count -
# truncation or encoder drift fails even if both legs drifted together.
NHEX=$(sed -n "s/^\[gd\] hex=\(.*\)$/\1/p" "$WORK/native.out")
WHEX=$(sed -n "s/^\[gd\] hex=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX" ] || { echo "FAIL: native hex payload missing"; exit 1; }
[ -n "$WHEX" ] || { echo "FAIL: wasip1 hex payload missing"; exit 1; }
[ "$NHEX" = "$WHEX" ] || { echo "FAIL: BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX}" = "$((NB * 2))" ] || { echo "FAIL: hex payload length != 2x declared bmp-bytes"; exit 1; }
# Textured-scene BMP: same cross-leg identity contract (hex2).
NHEX2=$(sed -n "s/^\[gd\] hex2=\(.*\)$/\1/p" "$WORK/native.out")
WHEX2=$(sed -n "s/^\[gd\] hex2=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX2" ] || { echo "FAIL: native hex2 payload missing"; exit 1; }
[ -n "$WHEX2" ] || { echo "FAIL: wasip1 hex2 payload missing"; exit 1; }
[ "$NHEX2" = "$WHEX2" ] || { echo "FAIL: textured BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX2}" = "$((NB2 * 2))" ] || { echo "FAIL: hex2 payload length != 2x declared bmp2-bytes"; exit 1; }
# Skinned-scene BMP: same cross-leg identity contract (hex3).
NHEX3=$(sed -n "s/^\[gd\] hex3=\(.*\)$/\1/p" "$WORK/native.out")
WHEX3=$(sed -n "s/^\[gd\] hex3=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX3" ] || { echo "FAIL: native hex3 payload missing"; exit 1; }
[ -n "$WHEX3" ] || { echo "FAIL: wasip1 hex3 payload missing"; exit 1; }
[ "$NHEX3" = "$WHEX3" ] || { echo "FAIL: skin BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX3}" = "$((NB3 * 2))" ] || { echo "FAIL: hex3 payload length != 2x declared bmp3-bytes"; exit 1; }
# Morphed-scene BMP: same cross-leg identity contract (hex4).
NHEX4=$(sed -n "s/^\[gd\] hex4=\(.*\)$/\1/p" "$WORK/native.out")
WHEX4=$(sed -n "s/^\[gd\] hex4=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX4" ] || { echo "FAIL: native hex4 payload missing"; exit 1; }
[ -n "$WHEX4" ] || { echo "FAIL: wasip1 hex4 payload missing"; exit 1; }
[ "$NHEX4" = "$WHEX4" ] || { echo "FAIL: morph BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX4}" = "$((NB4 * 2))" ] || { echo "FAIL: hex4 payload length != 2x declared bmp4-bytes"; exit 1; }
# KHR-scene BMP: same cross-leg identity contract (hex5).
NHEX5=$(sed -n "s/^\[gd\] hex5=\(.*\)$/\1/p" "$WORK/native.out")
WHEX5=$(sed -n "s/^\[gd\] hex5=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX5" ] || { echo "FAIL: native hex5 payload missing"; exit 1; }
[ -n "$WHEX5" ] || { echo "FAIL: wasip1 hex5 payload missing"; exit 1; }
[ "$NHEX5" = "$WHEX5" ] || { echo "FAIL: KHR BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX5}" = "$((NB5 * 2))" ] || { echo "FAIL: hex5 payload length != 2x declared bmp5-bytes"; exit 1; }
# Cubic-scene BMP: same cross-leg identity contract (hex6).
NHEX6=$(sed -n "s/^\[gd\] hex6=\(.*\)$/\1/p" "$WORK/native.out")
WHEX6=$(sed -n "s/^\[gd\] hex6=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX6" ] || { echo "FAIL: native hex6 payload missing"; exit 1; }
[ -n "$WHEX6" ] || { echo "FAIL: wasip1 hex6 payload missing"; exit 1; }
[ "$NHEX6" = "$WHEX6" ] || { echo "FAIL: cubic BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX6}" = "$((NB6 * 2))" ] || { echo "FAIL: hex6 payload length != 2x declared bmp6-bytes"; exit 1; }
# Material-scene BMP: same cross-leg identity contract (hex7).
NHEX7=$(sed -n "s/^\[gd\] hex7=\(.*\)$/\1/p" "$WORK/native.out")
WHEX7=$(sed -n "s/^\[gd\] hex7=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX7" ] || { echo "FAIL: native hex7 payload missing"; exit 1; }
[ -n "$WHEX7" ] || { echo "FAIL: wasip1 hex7 payload missing"; exit 1; }
[ "$NHEX7" = "$WHEX7" ] || { echo "FAIL: material BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX7}" = "$((NB7 * 2))" ] || { echo "FAIL: hex7 payload length != 2x declared bmp7-bytes"; exit 1; }
# Fidelity-scene BMP: same cross-leg identity contract (hex8).
NHEX8=$(sed -n "s/^\[gd\] hex8=\(.*\)$/\1/p" "$WORK/native.out")
WHEX8=$(sed -n "s/^\[gd\] hex8=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX8" ] || { echo "FAIL: native hex8 payload missing"; exit 1; }
[ -n "$WHEX8" ] || { echo "FAIL: wasip1 hex8 payload missing"; exit 1; }
[ "$NHEX8" = "$WHEX8" ] || { echo "FAIL: fidelity BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX8}" = "$((NB8 * 2))" ] || { echo "FAIL: hex8 payload length != 2x declared bmp8-bytes"; exit 1; }

# ---- GPU leg (native-only): decoded pixels -> nh_upload_atlas -> GPU mesh
# lane samples them -> composite -> readback proves the quadrant colors.
echo "building gltf.demo.gpu (GPU leg) ..."
blood build gltf.demo.gpu.main --dev -o "$WORK/gltf-demo-gpu"
sh scripts/with-wgpu.sh "$WORK/gltf-demo-gpu" > "$WORK/gpu.out" 2>&1 || {
    cat "$WORK/gpu.out"
    echo "FAIL: GPU leg exited non-zero"
    exit 1
}
cat "$WORK/gpu.out"
grep -q "\[gdg\] import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg import"; exit 1; }
grep -q "\[gdg\] dims=256x256 dims-ok=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg texture dims"; exit 1; }
grep -q "\[gdg\] upload=1" "$WORK/gpu.out" || { echo "FAIL: GPU leg atlas upload"; exit 1; }
grep -q "\[gdg\] draw=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg mesh draw"; exit 1; }
grep -q "\[gdg\] quads=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg sampled-texture pixels"; exit 1; }
# ---- Round-134 GPU-lane material witnesses (native GPU leg) ----
# The import arc's crossover: the GPU mesh lane's DEFAULT fragment stage now
# consumes the material state (albedo x texture + additive emission + unlit
# bypass) and the import records bridge to it. EXACT-BYTE oracles (the
# in-binary design note documents the k=1.0-exact lighting + integer-product
# derivations); the standing [gdg] lines above stay byte-identical.
grep -q "\[gdg\] mat-degenerate=true tl=(200,40,40) tr=(40,160,60) bl=(40,80,200) br=(200,180,40)" "$WORK/gpu.out" || { echo "FAIL: GPU leg material degenerate oracle (default-state raw texels)"; exit 1; }
grep -q "\[gdg\] mat-bridge=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg material bridge neutrality (imported record == default state)"; exit 1; }
grep -q "\[gdg\] mat-albedo=true tl=(100,40,10) tr=(20,160,15) bl=(20,80,50) br=(100,180,10)" "$WORK/gpu.out" || { echo "FAIL: GPU leg albedo x texture exact oracle"; exit 1; }
grep -q "\[gdg\] mat-emissive-oracle=true tl=(251,103,91) tr=(91,223,111) bl=(91,143,251) br=(251,243,91)" "$WORK/gpu.out" || { echo "FAIL: GPU leg emission addition exact oracle"; exit 1; }
grep -q "\[gdg\] mat-emissive=true adds=true zero-inert=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg emission zero-inert override"; exit 1; }
grep -q "\[gdg\] mat-unlit-oracle=true light-inv=true tl=(80,32,8) tr=(16,128,12) bl=(16,64,40) br=(80,144,8)" "$WORK/gpu.out" || { echo "FAIL: GPU leg unlit flat oracle + light invariance"; exit 1; }
grep -q "\[gdg\] mat-unlit-control=true flag-consumed=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg unlit flag consumption (k=0.5 control differs)"; exit 1; }
grep -q "\[gdg\] mat-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg material determinism"; exit 1; }
# ---- Round-135 GPU-lane alpha blending + PBR MR witnesses (native GPU leg) ----
# EXACT-BYTE oracles (the in-binary design note documents the dyadic-coverage
# integer-product derivations); the standing [gdg] lines above stay
# byte-identical (additive-only greps).
grep -q "\[gdg\] mat-alpha-bg=true px=(100,100,100)" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha canvas oracle"; exit 1; }
grep -q "\[gdg\] mat-alpha-import=true af=0.5 af-ok=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg translucent GLB import + alpha factor"; exit 1; }
grep -q "\[gdg\] mat-alpha-oracle=true tl=(150,70,70) tr=(70,130,80) bl=(70,90,150) br=(150,140,70)" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha src-over composite oracle"; exit 1; }
grep -q "\[gdg\] mat-alpha-opaque=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha=1.0 opaque-path parity (degenerate-frame identity)"; exit 1; }
grep -q "\[gdg\] mat-alpha-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha determinism"; exit 1; }
grep -q "\[gdg\] mat-alpha-refuse=true nan-rc=1 inf-rc=1 no-mutation framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha refusal battery + no-mutation"; exit 1; }
grep -q "\[gdg\] mat-mr-binary-ignore=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg binary-stage metallic/roughness ignore pin"; exit 1; }
# Shell-side arithmetic on the PBR-consumption framediff (the binary prints
# it; the >0 claim is re-derived here independently - a zero framediff would
# mean the PBR variant ignored the MR factors).
PGD=$(sed -nE 's/^\[gdg\] mat-mr-pbr-consumes=true framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$PGD" ] || { echo "FAIL: mat-mr-pbr-consumes framediff line missing"; exit 1; }
[ "$PGD" -gt 0 ] || { echo "FAIL: PBR variant did not consume metallic/roughness (framediff $PGD)"; exit 1; }
# ---- Arc C part 11 GPU-lane SLOT-TEXTURE witnesses (native GPU leg) ----
# The import arc's top remaining item: the mesh lane consumes the stored
# OCC/MR/EMI slot textures where its shading model allows (the R136 CPU-arm
# vocabulary mirrored GPU-side). EXACT-BYTE oracles (the in-binary design note
# documents the integer-product derivations); the GDG_S asset closes the R136
# gap note (tc=0 slot textures for the render leg); the standing [gdg] lines
# above stay BYTE-IDENTICAL (additive-only greps).
grep -q "\[gdg\] slot-import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot scene import shape"; exit 1; }
grep -q "\[gdg\] slot-fields=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot record oracle (tex/tc/strength element-wise)"; exit 1; }
# ARC A PART 52 (the demo bridge's sampler leg): the declared glTF sampler
# enums ride the GDG_S slot records VERBATIM (all four textures reference
# sampler 0: REPEAT/REPEAT + NEAREST-min/LINEAR-mag - the min filter is the
# ONLY non-default dimension vs the host's fixed LINEAR convention), and the
# bridged kind-2 OCC sampler is LIVE + RESTORABLE: clearing it makes the
# frame DIFFER from the bridged frame (NEAREST snaps the checker's
# quadrant-boundary band where the fixed LINEAR sampler blends - shell-side
# re-derived > 0; dropping the bridge's sampler wiring fires this) and
# re-setting the SAME record enums restores the bridged frame BYTE-
# IDENTICALLY (restore-framediff = 0).
grep -q "\[gdg\] slot-sam-enums=true mr=(10497,10497,9728,9985) occ=(10497,10497,9728,9985) emi=(10497,10497,9728,9985)" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot sampler enum oracle (declared enums ride the records verbatim)"; exit 1; }
grep -q "\[gdg\] slot-neutrality=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot opacity-path neutrality (no-slot render == degenerate frame)"; exit 1; }
grep -q "\[gdg\] slot-bridge-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot bridge (import records -> texture handles)"; exit 1; }
grep -q "\[gdg\] slot-occ-oracle=true tl=(150,30,30) tr=(40,160,60) bl=(30,60,150) br=(200,180,40)" "$WORK/gpu.out" || { echo "FAIL: GPU leg OCC ambient-floor scaling exact oracle"; exit 1; }
# Shell-side arithmetic on the sampler-live teeth (the binary prints both
# framediffs; re-derived here independently - a zero clear-framediff would
# mean the bridged OCC sampler was inert OR the bridge never wired it, and a
# non-zero restore-framediff would mean the re-bridge drifted).
grep -qE "\[gdg\] slot-sam-live=true clear-framediff=[0-9]+ restore-framediff=[0-9]+" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot sampler-live line missing or not true"; exit 1; }
SLSL=$(sed -nE 's/^\[gdg\] slot-sam-live=true clear-framediff=([0-9]+) restore-framediff=([0-9]+).*$/\1 \2/p' "$WORK/gpu.out")
[ -n "$SLSL" ] || { echo "FAIL: slot-sam-live framediff line missing"; exit 1; }
read SLSLC SLSLR <<SLSLEOF
$SLSL
SLSLEOF
[ "$SLSLC" -gt 0 ] || { echo "FAIL: bridged OCC sampler not discriminating (clear-framediff $SLSLC - the bridge's sampler wiring inert?)"; exit 1; }
[ "$SLSLR" -eq 0 ] || { echo "FAIL: slot-sam-live re-bridge drifted (restore-framediff $SLSLR)"; exit 1; }
# ARC A PART 53 (the atlas lane's BASE-TEXTURE sampler wiring - the final
# texture class whose declared sampler rode no wiring) + PART 55 RE-PIN (the
# R181 deferred item resolved): tex 0's declared sampler enums ride the GD2
# record VERBATIM (REPEAT/REPEAT + NEAREST-min/LINEAR-mag - NON-default vs the
# host's fixed CLAMP+LINEAR convention in BOTH dimensions), and the run()
# main-scene upload now RIDES gdm_upload_tex (part 55 - the generated chain
# crosses the FFI boundary on the demo's last single-level production path).
# GD2 MINIFIES (~0.32 px/texel, LOD ~1.6), so with the chain present the two
# atlas sampler states select/filter differently (the bridged declared
# (Nearest-min, Nearest-mipmap) sampler vs the fixed shared (Linear-min,
# Nearest-mipmap-sentinel) sampler) - the witness takes the DISCRIMINATION
# shape (the slot-sam-live precedent, INVERTED from the R177-R181 neutrality
# pin that held only while the upload was single-level): clearing the override
# makes the frame DIFFER from the mat-degenerate reference (clear-framediff >
# 0, shell-side re-derived; measured 972 at the re-pin - a ZERO clear-
# framediff FIRES this: the chain stopped crossing / an un-routing regression,
# or the sampler went inert) and re-setting the SAME record enums restores the
# reference frame BYTE-IDENTICALLY (restore-framediff = 0). The interior
# quadrant probes stay BIT-EXACT under the routed chain (solid quadrants are
# mip-invariant - every standing oracle above/below proves it live); the
# WITHIN-LEVEL discriminating mechanism stays witnessed by the part-13 suite
# (sam-filter/sam-repeat) + the slot-sam-live precedent (coarse 8x8 checker).
grep -q "\[gdg] base-sam-bridge-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texture sampler bridge"; exit 1; }
grep -q "\[gdg] base-sam-enums=true base=(10497,10497,9728,9985)" "$WORK/gpu.out" || { echo "FAIL: GPU leg base sampler enum oracle (declared enums ride the record verbatim)"; exit 1; }
grep -qE "\[gdg] base-sam-live=true clear-framediff=[0-9]+ restore-framediff=[0-9]+" "$WORK/gpu.out" || { echo "FAIL: GPU leg base sampler-live line missing or not true"; exit 1; }
BSAM=$(sed -nE 's/^\[gdg] base-sam-live=true clear-framediff=([0-9]+) restore-framediff=([0-9]+).*$/\1 \2/p' "$WORK/gpu.out")
[ -n "$BSAM" ] || { echo "FAIL: base-sam-live framediff line missing"; exit 1; }
read BSAMC BSAMR <<BSAMLEOF
$BSAM
BSAMLEOF
[ "$BSAMC" -gt 0 ] || { echo "FAIL: routed chain + bridged atlas sampler not discriminating (clear-framediff $BSAMC - the chain stopped crossing (un-routed regression?) or the sampler went inert)"; exit 1; }
[ "$BSAMR" -eq 0 ] || { echo "FAIL: base-sam-live re-set drifted (restore-framediff $BSAMR)"; exit 1; }
grep -q "\[gdg] slot-emi-lit=true tl=(178,138,138) tr=(137,167,142) bl=(10,20,50) br=(178,173,138)" "$WORK/gpu.out" || { echo "FAIL: GPU leg EMI multiply exact oracle (per-channel, black-texel zeroing)"; exit 1; }
grep -q "\[gdg\] slot-emi-unlit=true survives=true flag-consumed=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg EMI unlit survival + flag consumption"; exit 1; }
grep -q "\[gdg\] slot-mr-binary-ignore=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg binary-stage MR ignore pin"; exit 1; }
# Shell-side arithmetic on the PBR MR-consumption framediff AND the spatial
# divergence claim (the binary prints both; re-derived here independently - a
# zero framediff OR a missing spatial=true would mean per-texel MR was ignored).
SPD=$(sed -nE 's/^\[gdg\] slot-mr-pbr-consumes=true spatial=true framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$SPD" ] || { echo "FAIL: slot-mr-pbr-consumes framediff line missing"; exit 1; }
[ "$SPD" -gt 0 ] || { echo "FAIL: PBR variant did not consume per-texel MR (framediff $SPD)"; exit 1; }
grep -q "\[gdg\] slot-det=true vs-slocc=true framediff=0 slocc-framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot determinism + state consistency"; exit 1; }
# ARC C PART 12 PIN FLIP (justified - the R137 two-pin-flip precedent): the
# kind-1 refusal that pinned the NRM deferral LIFTS now that the GPU tangent
# plumbing landed. The old single battery line (nrm-rc=1 ... cnrm-rc=1) splits
# into TWO witnesses: slot-nrm-lift (the kind-1 set/clear pair ACCEPTS, rc 0)
# and slot-refuse (the remaining refusals unchanged + the no-mutation proof
# extended over the bind+clear cycle).
grep -q "\[gdg\] slot-nrm-lift=true nrm-rc=0 cnrm-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg NRM lift witness (kind 1 accepted)"; exit 1; }
grep -q "\[gdg\] slot-refuse=true k4-rc=1 kneg-rc=1 w0-rc=1 hneg-rc=1 ck4-rc=1 snan-rc=1 no-mutation framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot refusal battery (kinds / dims / NaN strength) + no-mutation"; exit 1; }
# ---- Arc C part 12 GPU-lane TANGENT witnesses (native GPU leg) ----
# The import arc's top follow-up closed: mesh_flatten_tan's stride-48 stream
# crosses the FFI boundary into nh_draw_mesh_tan_3d, the split-when-inert
# routing renders tangent-bearing meshes IDENTICALLY to their twins (the
# plumbing-inertness pin), and the lifted kind-1 binding feeds the tan-NRM
# variant's fs_mesh_pbr_tbn (the R137-mirrored TBN construction). EXACT-BYTE
# oracles: the GDG_N asset's tangents are dyadic-exact (T=(1,0,0), w=+1), its
# normal map a solid flat blue; the consumption frames match the in-binary
# closed-form gdn_oracle_px (Blood f32 TBN + pbr_shade port) within +-1 at
# every probe, AND the tilt/mirror/scale frames DIFFER from the geometric
# reference beyond the near-identity band (the consumption is real). The
# standing [gdg] lines above stay BYTE-IDENTICAL (measured diff against the
# pre-change capture; the S-g battery's documented pin flip splits into
# slot-nrm-lift + slot-refuse above).
grep -q "\[gdg\] tan-import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg tangent import shape"; exit 1; }
grep -q "\[gdg\] tan-fields=true nrm-slot=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg element-wise tangent / NRM slot oracle"; exit 1; }
grep -q "\[gdg\] tan-flatten=true verts=48 idxs=6" "$WORK/gpu.out" || { echo "FAIL: GPU leg stride-48 flatten prefix identity"; exit 1; }
grep -q "\[gdg\] tan-inert-draw=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg tan-entry draw rc"; exit 1; }
grep -q "\[gdg\] tan-inert=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg plumbing-inertness (tangent render != twin?)"; exit 1; }
grep -q "\[gdg\] nrm-flat-bind-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg NRM bind rc (kind 1 accepted)"; exit 1; }
grep -q "\[gdg\] nrm-flat-oracle=true geo-oracle=true near-identity=true framediff=0 px=(0,0,255) orc=(0,0,255) geo-px=(0,0,255) geo-orc=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg flat-blue near-identity + dual oracle"; exit 1; }
grep -q "\[gdg\] nrm-tilt-oracle=true consumed=true framediff=[0-9]\+ px=(0,0,181) orc=(0,0,181)" "$WORK/gpu.out" || { echo "FAIL: GPU leg red-tilt oracle + consumption"; exit 1; }
# Shell-side arithmetic on the tilt framediff (the binary prints it; the > 8
# claim is re-derived here independently - a zero would mean the tilt was NOT
# consumed and the witness vacuous).
NTD=$(sed -nE 's/^\[gdg\] nrm-tilt-oracle=true consumed=true framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$NTD" ] || { echo "FAIL: nrm-tilt framediff line missing"; exit 1; }
[ "$NTD" -gt 8 ] || { echo "FAIL: red tilt not consumed (framediff $NTD)"; exit 1; }
grep -q "\[gdg\] nrm-scale-consumed=true framediff=[0-9]\+" "$WORK/gpu.out" || { echo "FAIL: GPU leg nrm_scale consumption (pad2)"; exit 1; }
NSD=$(sed -nE 's/^\[gdg\] nrm-scale-consumed=true framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$NSD" ] || { echo "FAIL: nrm-scale framediff line missing"; exit 1; }
[ "$NSD" -gt 0 ] || { echo "FAIL: nrm_scale not consumed (framediff $NSD)"; exit 1; }
grep -q "\[gdg\] nrm-mirror-oracle=true/true differs=true framediff=[0-9]\+ wp1=(88,117,0) wm1=(0,0,0)" "$WORK/gpu.out" || { echo "FAIL: GPU leg handedness mirror pair (oracle + sign-fold divergence)"; exit 1; }
NMD=$(sed -nE 's/^\[gdg\] nrm-mirror-oracle=true\/true differs=true framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$NMD" ] || { echo "FAIL: nrm-mirror framediff line missing"; exit 1; }
[ "$NMD" -gt 0 ] || { echo "FAIL: handedness mirror not discriminating (framediff $NMD)"; exit 1; }
grep -q "\[gdg\] nrm-absent=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg NRM-absent byte-identity"; exit 1; }
grep -q "\[gdg\] nrm-gate-fallback=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg partial-tangent gate fallback"; exit 1; }
grep -q "\[gdg\] nrm-det=true vs-n3=true framediff=0 n3-framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg NRM determinism"; exit 1; }
# ---- Arc C part 13 GPU-lane SAMPLER witnesses (native GPU leg) ----
# The import arc's top remaining item closed GPU-side: per-texture sampler
# objects built from the stored glTF enums replace the fixed shared sampler
# where the enums demand it. EXACT-BYTE oracles (the in-binary design note
# documents the quadrant-fold derivations; probe placement stays inside solid
# texel regions so the backend's half-texel LINEAR convention cannot move a
# probe out of its quadrant); the standing [gdg] lines above stay BYTE-
# IDENTICAL (measured diff against the pre-change capture: 53/53 lines).
grep -q "\[gdg\] sam-import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg sampler scene import shape"; exit 1; }
grep -q "\[gdg\] sam-mirror-import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg mirror sampler scene import shape"; exit 1; }
grep -q "\[gdg\] sam-enums=true rp=(10497,33071,9985,9985) mir=(33648,33071,9985,9985)" "$WORK/gpu.out" || { echo "FAIL: GPU leg declared sampler enum oracle (REPEAT / MIRRORED_REPEAT verbatim)"; exit 1; }
grep -q "\[gdg\] sam-neutral=true det-framediff=0 restore-framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg sampler neutrality (CLAMP+LINEAR bridge == default frame + determinism)"; exit 1; }
grep -q "\[gdg\] sam-repeat=true a=(200,40,40) b=(200,40,40) clamp-b=(40,160,60)" "$WORK/gpu.out" || { echo "FAIL: GPU leg REPEAT wrap oracle + CLAMP control teeth"; exit 1; }
grep -q "\[gdg\] sam-filter=true ndiff=[0-9]\+ nb=(200,40,40) lb=(200,40,40)" "$WORK/gpu.out" || { echo "FAIL: GPU leg NEAREST-vs-LINEAR divergence pair"; exit 1; }
# Shell-side arithmetic on the filter-divergence framediff (the binary prints
# it; the >0 claim is re-derived here independently - a zero would mean the
# filter enums were NOT consumed and the witness vacuous).
FND=$(sed -nE 's/^\[gdg\] sam-filter=true ndiff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$FND" ] || { echo "FAIL: sam-filter ndiff line missing"; exit 1; }
[ "$FND" -gt 0 ] || { echo "FAIL: NEAREST-vs-LINEAR divergence vacuous (ndiff $FND)"; exit 1; }
grep -q "\[gdg\] sam-mirror=true p1=(200,40,40) p2=(40,160,60) swap-p1=(40,160,60) swap-p2=(200,40,40)" "$WORK/gpu.out" || { echo "FAIL: GPU leg MIRRORED_REPEAT triangle-wave pair + REPEAT swap-control teeth"; exit 1; }
grep -q "\[gdg\] sam-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg sampler determinism"; exit 1; }
grep -q "\[gdg\] sam-refuse=true k4-rc=1 kneg-rc=1 ck4-rc=1 unk-rc=0 clear-rc=0 restore-framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg sampler refusal battery + unknown-enum fail-safe + clear-cycle restore identity"; exit 1; }
# ---- Arc C part 14 GPU-lane MULTI-UV witnesses (native GPU leg) ----
# The import arc's top remaining item post-R139 closed GPU-side: mesh_flatten_uv1's
# stride-60 stream (pos3 nrm3 uv2 tan4 uv1_2 + the uv1-presence flag) crosses
# nh_draw_mesh_uv1_3d; the split-when-inert routing renders uv1-bearing meshes
# IDENTICALLY to their twins whenever no routing is requested; the EMI route to
# uv1 (texCoord == 1, the R139 CPU-oracle anchor translated) samples the RIGHT
# half of the discrimination texture EXACTLY under the unlit carrier (albedo
# BLACK + emission WHITE -> out = emi_texel), and the refusal battery fails
# closed (partial-uv1 + route -> rc 1; kind-1 NRM route -> rc 1; no mutation).
# EXACT-BYTE oracles (the in-binary design note documents the unlit-carrier
# derivation); the standing [gdg] lines above stay BYTE-IDENTICAL (measured diff
# against the HEAD-baseline capture: 63/63 lines).
grep -q "\[gdg\] uv-import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg multi-UV scene import shape"; exit 1; }
grep -q "\[gdg\] uv-fields=true dims=64x64 tc=1" "$WORK/gpu.out" || { echo "FAIL: GPU leg element-wise uv1 / slot-tex_coord oracle"; exit 1; }
grep -q "\[gdg\] uv-flatten=true verts=60 idxs=6" "$WORK/gpu.out" || { echo "FAIL: GPU leg stride-60 flatten prefix identity"; exit 1; }
grep -q "\[gdg\] uv-bridge-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg multi-UV EMI bridge (import record -> texture handle)"; exit 1; }
grep -q "\[gdg\] uv-inert-draw=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg uv1-entry draw rc"; exit 1; }
grep -q "\[gdg\] uv-inert=true framediff=0 px=(255,0,0)" "$WORK/gpu.out" || { echo "FAIL: GPU leg plumbing-inertness (uv1 render != twin?) / carrier anchor"; exit 1; }
grep -q "\[gdg\] uv-route-oracle=true consumed=true framediff=[0-9]\+ px=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg uv1-routed EMI oracle (RIGHT half BLUE) + consumption"; exit 1; }
# Shell-side arithmetic on the discrimination framediff (the binary prints it;
# the >0 claim is re-derived here independently - a zero would mean the uv1
# routing was NOT consumed and the witness vacuous).
UVD=$(sed -nE 's/^\[gdg\] uv-route-oracle=true consumed=true framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$UVD" ] || { echo "FAIL: uv-route framediff line missing"; exit 1; }
[ "$UVD" -gt 0 ] || { echo "FAIL: uv1 routing not consumed (framediff $UVD)"; exit 1; }
grep -q "\[gdg\] uv-restore=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg uv1 route-off restore identity (bidirectional consumption)"; exit 1; }
grep -q "\[gdg\] uv-det=true framediff=0 vs-route=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg multi-UV determinism"; exit 1; }
# ARC C PART 15 PIN FLIP (justified - the R138 two-pin-flip precedent): the
# kind-1 refusal that pinned the composed-variant deferral LIFTS now that the
# composed tan+uv1 variant landed. The old single battery line (partial-rc=1
# k1-rc=1 ...) splits into TWO witnesses: uv-refuse (the remaining refusals
# unchanged + the no-mutation proof) and uv-k1-lift (the kind-1 set/clear pair
# ACCEPTS, rc 0).
grep -q "\[gdg\] uv-refuse=true partial-rc=1 no-mutation framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg multi-UV refusal battery (partial-uv1 / no-mutation)"; exit 1; }
grep -q "\[gdg\] uv-k1-lift=true k1-rc=0 k1-clear-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg kind-1 lift witness (setter accepts)"; exit 1; }
# ---- Arc C part 15 GPU-lane COMPOSED tan+uv1 witnesses (native GPU leg) ----
# The shader arc's top remaining item post-R140 closed: ONE pipeline variant
# (fs_mesh_pbr_tbn_uv1) consumes TBN normal mapping AND uv1 slot discrimination
# in a single draw; the kind-1 route refusal LIFTS. EXACT-BYTE oracles: the
# GDG_TV asset's imported half-split NRM pixels bridge to the composed path -
# uv0 = (0.25,0.5) -> LEFT flat blue (the TG3 near-identity anchor), uv1 =
# (0.75,0.5) -> RIGHT red-dominant tilt (the TG4 texel); frame A (kind-1 OFF)
# matches gdn_oracle_px(flat-blue) within +-1, frame B (kind-1 ON) matches
# gdn_oracle_px(red-tilt) within +-1 AND DIFFERS from frame A beyond the
# near-identity band (the composition consumed - a dead TBN block OR a dead
# select() routing each collapses the pair); flag-off restores frame A
# BYTE-IDENTICALLY (bidirectional); the refusal battery fails closed (partial-
# tangent / NRM-unbound / PBR-off + kind-1 -> rc 1; no mutation); determinism.
# The standing [gdg] lines above stay BYTE-IDENTICAL (measured diff against the
# HEAD-baseline capture; the uv-refuse battery's documented pin flip splits
# into uv-refuse + uv-k1-lift above).
grep -q "\[gdg\] tv-import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed scene import shape"; exit 1; }
grep -q "\[gdg\] tv-fields=true dims=64x64 tc=1" "$WORK/gpu.out" || { echo "FAIL: GPU leg element-wise tangent / uv1 / NRM-slot-tex_coord oracle"; exit 1; }
grep -q "\[gdg\] tv-flatten=true verts=60 idxs=6" "$WORK/gpu.out" || { echo "FAIL: GPU leg stride-60 flatten prefix identity"; exit 1; }
grep -q "\[gdg\] tv-bridge-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed NRM bridge (imported record -> texture handle)"; exit 1; }
grep -q "\[gdg\] tv-frameA-oracle=true px=(\([0-9]\+\),\([0-9]\+\),\([0-9]\+\)) orc=(\([0-9]\+\),\([0-9]\+\),\([0-9]\+\))" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed frame-A (uv0 flat-blue) oracle"; exit 1; }
grep -q "\[gdg\] tv-composed=true oracleB=true framediff=[0-9]\+ pxB=(\([0-9]\+\),\([0-9]\+\),\([0-9]\+\)) orcB=(\([0-9]\+\),\([0-9]\+\),\([0-9]\+\))" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed frame-B (uv1 red-tilt) oracle + consumption"; exit 1; }
# Shell-side arithmetic on the composition framediff (the binary prints it;
# the >8 claim is re-derived here independently - a zero would mean the
# composition was NOT consumed and the witness vacuous).
TVCD=$(sed -nE 's/^\[gdg\] tv-composed=true oracleB=true framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$TVCD" ] || { echo "FAIL: tv-composed framediff line missing"; exit 1; }
[ "$TVCD" -gt 8 ] || { echo "FAIL: composition not consumed (framediff $TVCD)"; exit 1; }
grep -q "\[gdg\] tv-restore=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed flag-off restore identity (bidirectional consumption)"; exit 1; }
grep -q "\[gdg\] tv-k1-lift=true k1-rc=0 k1-clear-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed kind-1 lift setter witness"; exit 1; }
grep -q "\[gdg\] tv-refuse=true partial-rc=1 unbound-rc=1 pbroff-rc=1 no-mutation framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed refusal battery (partial / unbound / pbr-off / no-mutation)"; exit 1; }
grep -q "\[gdg\] tv-det=true framediff=0 vs-frameB=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg composed determinism"; exit 1; }
# ARC A PART 54 (the NRM slot sampler wiring - the glTF -> GPU sampler chain's
# LAST texture class): the demo's ONE glTF-declared NRM texture (GDG_TV's
# normalTexture, texCoord 1) now rides its declared sampler enums through
# nh3d_set_slot_sampler_3d(1,...) (the tan-NRM lane's binding-14 override; the
# R176 slot / R177 base-color precedent). nrm-sam-bridge-rc (the wiring
# landed), nrm-sam-enums (the declared CLAMP/CLAMP/NEAREST/LINEAR enums ride
# the record verbatim), nrm-sam-neutral (the wired sampler is render-NEUTRAL
# on this sampler-invariant scene - the two-color uniform halves + constant
# interior UVs make NEAREST-min and LINEAR-min indistinguishable at every
# sample point; clear/reset framediffs both zero; the discriminating mechanism
# lives in host-depth-check.sh's SECTION SKI3). The standing [gdg] lines above
# stay BYTE-IDENTICAL (additive-only greps).
grep -q "\[gdg\] nrm-sam-bridge-rc=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg NRM slot sampler bridge (kind 1 wiring dropped?)"; exit 1; }
grep -q "\[gdg\] nrm-sam-enums=true nrm=(33071,33071,9728,9985)" "$WORK/gpu.out" || { echo "FAIL: GPU leg NRM sampler enum oracle (declared enums ride the record verbatim)"; exit 1; }
grep -qE "\[gdg\] nrm-sam-neutral=true clear-framediff=[0-9]+ restore-framediff=[0-9]+" "$WORK/gpu.out" || { echo "FAIL: GPU leg NRM sampler-neutral line missing or not true"; exit 1; }
NSAM=$(sed -nE 's/^\[gdg] nrm-sam-neutral=true clear-framediff=([0-9]+) restore-framediff=([0-9]+).*$/\1 \2/p' "$WORK/gpu.out")
[ -n "$NSAM" ] || { echo "FAIL: nrm-sam-neutral framediff line missing"; exit 1; }
read NSAMC NSAMR <<NSAMLEOF
$NSAM
NSAMLEOF
[ "$NSAMC" -eq 0 ] || { echo "FAIL: bridged NRM sampler changed the frame (clear-framediff $NSAMC - the witness scene is no longer sampler-invariant; assess re-pin scope)"; exit 1; }
[ "$NSAMR" -eq 0 ] || { echo "FAIL: nrm-sam-neutral re-set drifted (restore-framediff $NSAMR)"; exit 1; }
# ---- Arc C part 16 GPU-lane baseColor texCoord routing witnesses (native GPU leg) ----
# The shader arc's "real adjacent gap" post-R141 closed GPU-side: the R140 CPU
# arm's Sw3DMat.base_tex_uv1 semantics mirrored (the base-color atlas sample
# routes to uv1 inside the stride-60 variants under the mesh gate, INERT-to-
# factors-only on gate failure). Carrier: UNLIT under PBR ON, albedo WHITE +
# emission ZERO -> out = btex EXACTLY. The GDG_BU asset (glb_bu_data.blood -
# the resolver-budget split sibling; derived from GDG_U: material swap
# emissiveTexture -> baseColorTexture {index 0, texCoord 1}) bridges its
# imported pixels to the ATLAS. Oracles: bu-default (base OFF -> WHITE - the
# pre-part-16 W3 absent-byte-identity anchor); bu-route (base ON + gate pass
# -> the RIGHT half BLUE EXACTLY via uv1, framediff > 0 vs default - the
# discrimination); bu-gate-inert (uv1-less twin + base ON -> WHITE BYTE-
# IDENTICAL to the default frame - the R140 CPU arm's factors-only outcome,
# NEVER a uv0 landing); bu-restore-det (flag-off restores the default frame
# byte-identically + twin determinism + no drift). The refusal battery + the
# binary-lane uv0 cross-lane pair are pinned by host-depth-check.sh's SECTION
# BU (BU0b/BU4/BU6). The standing [gdg] lines above stay BYTE-IDENTICAL
# (measured diff against the pre-change capture: 86/86 lines).
grep -q "\[gdg\] bu-import=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord import shape"; exit 1; }
grep -q "\[gdg\] bu-fields=true dims=64x64 btex=0 btc=1" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord field oracle (base_tex resolved + base_tex_coord == 1 verbatim)"; exit 1; }
grep -q "\[gdg\] bu-shape green" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord shape suite"; exit 1; }
grep -q "\[gdg\] bu-flatten=true verts=60 idxs=6" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord flatten (stride-60 prefix identity / uv1 lanes / twin)"; exit 1; }
grep -q "\[gdg\] bu-default=true px=(255,255,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord default frame (W3 white anchor)"; exit 1; }
grep -q "\[gdg\] bu-route=true framediff=9248 px=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord discrimination (uv1 BLUE oracle / consumption)"; exit 1; }
grep -q "\[gdg\] bu-gate-inert=true vs-default=0 vs-routed=9248" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord mesh-gate INERT (factors-only, never uv0)"; exit 1; }
grep -q "\[gdg\] bu-restore-det=true restore-framediff=0 det-framediff=0 vs-route=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord restore identity + determinism"; exit 1; }
grep -q "\[gdg\] bu-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg base-texcoord suite not green"; exit 1; }
# ---- Arc C part 17: BINARY-FAMILY base-uv1 routing witnesses (GPU leg) ----
# The shader arc's TOP post-R142 item closed: R142 routed baseColorTexture.
# texCoord == 1 to uv1 on the TWO stride-60 PBR variants; this suite mirrors
# those semantics onto the BINARY family's DEFAULT stage (PBR OFF) via the lazy
# stride-60 binary uv1 pipeline variant (g_3d_pipe_binuv1 - the R140/R141
# lazy-variant pattern, NOT main-pipeline vertex-state surgery). The witness
# GLB is the R142 GDG_BU asset REUSED (glb_bv_data.blood sibling; no new
# asset). Carrier: UNLIT under PBR OFF, albedo WHITE + emission ZERO -> out =
# btex EXACTLY. Oracles: bv-default (base OFF -> the stride-60 stream SPLITS
# down to the standard binary chain, which samples uv0 -> the LEFT half RED
# EXACTLY - the UNCHANGED default / absent-byte-identity anchor); bv-route
# (base ON + gate pass -> the binary uv1 variant samples uv1 -> the RIGHT half
# BLUE EXACTLY, framediff > 0 vs default - the BINARY-LANE discrimination,
# RED != BLUE); bv-gate-inert (uv1-less twin + base ON -> WHITE - INERT-to-
# factors-only, NEVER a uv0 landing); bv-restore-det (flag-off restores the
# default frame byte-identically + twin determinism + no drift). The setter
# battery + the slot-routing refusal + the PBR-on parity are pinned by host-
# depth-check.sh's SECTION BV + BU6. The standing [gdg] lines above stay
# BYTE-IDENTICAL (measured diff against the pre-change capture).
grep -q "\[gdg\] bv-default=true px=(255,0,0)" "$WORK/gpu.out" || { echo "FAIL: GPU leg binary-base-uv1 default frame (uv0 RED anchor - unchanged default)"; exit 1; }
grep -q "\[gdg\] bv-route=true framediff=9248 px=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg binary-base-uv1 discrimination (uv1 BLUE oracle / consumption)"; exit 1; }
grep -q "\[gdg\] bv-gate-inert=true px=(255,255,255) vs-default=9248 vs-routed=9248" "$WORK/gpu.out" || { echo "FAIL: GPU leg binary-base-uv1 mesh-gate INERT (factors-only, never uv0)"; exit 1; }
grep -q "\[gdg\] bv-restore-det=true restore-framediff=0 det-framediff=0 vs-route=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg binary-base-uv1 restore identity + determinism"; exit 1; }
grep -q "\[gdg\] bv-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg binary-base-uv1 suite not green"; exit 1; }
# ---- Arc C part 18: remaining binary-stage uv1 compositions (GPU leg) ----
# The shader arc's TIER-1 post-R143 item: R143 routed base-uv1 on the binary
# family's DEFAULT stage; this suite witnesses the two LANDED compositions -
# the TRANSPARENT stage (fs_mesh_alpha: blend + depth-write-off over the gated
# base sample) and the MRT stage (fs_mrt: TWO color targets, target-0 albedo
# via the gated base sample) - each a lazy stride-60 variant sharing the
# part-14 uv1 resources (glb_bw_data.blood sibling; no new asset - the R142
# GDG_BU GLB reused). Carrier: UNLIT under PBR OFF, albedo WHITE + emission
# ZERO + mat-alpha 0.5 -> out.rgb = btex, ea = 0.5 EXACTLY; the imported
# half-split pixels bridge to the atlas with parity-safe re-values (left
# half (255,1,0), right half (1,1,254)) so every asserted byte is an INTEGER
# src-over composite over the engine clear (3,3,6) at coverage 0.5. Oracles:
# bw-alpha-default (base OFF -> the stride-60 stream SPLITS down to the
# standard chain, whose alpha selection rule routes through the STANDING
# transparent variant, which samples uv0 -> (129,2,3) EXACTLY - the UNCHANGED
# default / absent-byte-identity anchor); bw-alpha-route (base ON + gate pass
# -> the ALPHA-uv1 composition samples uv1 -> (2,2,130) EXACTLY, framediff > 0
# vs default - the TRANSPARENT-LANE discrimination); bw-gate-inert (uv1-less
# twin + base ON -> the white-literal INERT outcome, witnessed as a canvas
# pair (101,101,101) -> (178,178,178) EXACTLY - NEVER a uv0 landing); bw-det
# (twin determinism + no drift); bw-mrt-route (MRT ON at ambient 1.0 over the
# all-lit map -> target 0 = the uv1 texel (1,1,254) EXACTLY); bw-mrt-gate-
# inert (twin -> the white-literal INERT outcome (255,255,255) EXACTLY,
# framediff > 0). The aux-target readback + the routing-precedence pins (the
# deferred-stage fall-through, the MRT-over-alpha precedence) are pinned by
# host-depth-check.sh's SECTION BW. The standing [gdg] lines above stay
# BYTE-IDENTICAL (measured diff against the pre-change capture).
grep -q "\[gdg\] bw-alpha-default=true px=(129,2,3)" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha-composition default frame (uv0 LEFT parity-safe anchor - unchanged default)"; exit 1; }
grep -q "\[gdg\] bw-alpha-route=true framediff=9248 px=(2,2,130)" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha-composition discrimination (uv1 RIGHT oracle / consumption)"; exit 1; }
grep -q "\[gdg\] bw-gate-inert=true px=(178,178,178) vs-routed=12164" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha-composition mesh-gate INERT (canvas-pair factors-only, never uv0)"; exit 1; }
grep -q "\[gdg\] bw-det=true det-framediff=0 vs-route=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha-composition determinism"; exit 1; }
grep -q "\[gdg\] bw-mrt-route=true px=(1,1,254)" "$WORK/gpu.out" || { echo "FAIL: GPU leg MRT-composition discrimination (target 0 = uv1 texel oracle)"; exit 1; }
grep -q "\[gdg\] bw-mrt-gate-inert=true px=(255,255,255) vs-route=13872" "$WORK/gpu.out" || { echo "FAIL: GPU leg MRT-composition mesh-gate INERT (white-literal, never uv0)"; exit 1; }
grep -q "\[gdg\] bw-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg alpha+MRT composition suite not green"; exit 1; }
# ARC C PART 19 (PCF+uv1 composition): the shader arc's TIER-1 post-R144 item
# landed via the DEDICATED 8-entry layout (the PCF variant's 7 bindings +
# UvcU@7) + its OWN bind group/PCFP uniform + the NEW resize capture site
# across the three rebuild paths (glb_bpx_data.blood sibling; no new asset -
# the R142 GDG_BU GLB reused). Carrier: LIT under PBR OFF, albedo WHITE +
# emission ZERO + unlit OFF + mat-alpha 1.0 (the PCF stage reads NO material
# fields; the binuv1 fall-through reduces to btex * lam * sh at these defaults);
# the imported half-split pixels bridge to the atlas RAW (the OPAQUE lane needs
# no parity-safe re-value). A CASTER quad (center (0.3, 0.8, 0.5), half 0.3)
# renders into the shadow map ALONE; with L=(0,0,1) the shadow falls straight
# down spanning world x in [0, 0.6] - its EDGE crosses the anchor (0, 0.8, 0),
# so the r=2 kernel's 5-texel window straddling the edge yields STRICTLY
# INTERMEDIATE factors where the binary single tap is EXTREME. Oracles:
# bpx-disc (F1 = PCF ON + base ON -> the PCF-uv1 composition; F2 = PCF OFF +
# base ON -> the binuv1 fall-through: the frames DIFFER exactly at the penumbra
# band - EVERY differing pixel: F2's B channel EXTREME (0/255), F1's B channel
# STRICTLY INTERMEDIATE, hue channels IDENTICAL; plus the deep-extreme
# CONVERGENCE count - the R103 N3 pattern over the uv1 lane); bpx-gate-inert
# (uv1-less twin + base ON -> the white-literal INERT outcome (255,255,255)
# EXACTLY over the all-lit map - NEVER a uv0 landing); bpx-det (twin
# determinism + no drift). The resize-capture participation witness (the
# dedicated bind group surviving TWO scene-resize rebuilds byte-identically) +
# the routing-precedence pins are pinned by host-depth-check.sh's SECTION BPX.
# The standing [gdg] lines above stay BYTE-IDENTICAL (measured diff against the
# pre-change capture).
grep -q "\[gdg\] bpx-disc=true diff=320 mid=320 hue=320 conv=4304" "$WORK/gpu.out" || { echo "FAIL: GPU leg PCF-composition discrimination (penumbra band / tap-average relationships / convergence)"; exit 1; }
grep -q "\[gdg\] bpx-gate-inert=true px=(255,255,255) vs-routed=9824" "$WORK/gpu.out" || { echo "FAIL: GPU leg PCF-composition mesh-gate INERT (white-literal, never uv0)"; exit 1; }
grep -q "\[gdg\] bpx-det=true det-framediff=0 vs-route=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg PCF-composition determinism"; exit 1; }
grep -q "\[gdg\] bpx-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg PCF+uv1 composition suite not green"; exit 1; }
# ARC C PART 20 (CASCADE+uv1 composition): the shader arc's TIER-1 post-R145
# item (the HEAVIEST composition) landed via the DEDICATED 9-entry layout (the
# cascade variant's 8 bindings - TWO depth textures + CascU - + UvcU@8) + its
# OWN bind group/CascU uniform + the NEW dual-cascade-view resize capture site
# mirroring the sites 11/12 rebind shape across the three rebuild paths
# (glb_bca_data.blood sibling; no new asset - the R142 GDG_BU GLB reused).
# Carrier: LIT under PBR OFF, albedo WHITE + emission ZERO + unlit OFF +
# mat-alpha 1.0 (the cascade stage reads NO material fields; the binuv1
# fall-through reduces to btex * lam * sh at these defaults); the imported
# half-split pixels bridge to the atlas RAW. A CASTER quad (center (0.3, 0.8,
# 0.5), half 0.3) renders into the CASCADE maps ALONE (the binary map stays
# all-lit - the F2 control); with L=(0,0,1) the shadow falls straight down
# spanning world x in [0, 0.6]. The receiver sits at view distance 24 -> RANGE
# 1's hard select (split at blend 0.5: mid ~ 20.94, band ~ 0.65). Oracles:
# bca-disc (F1 = cascade ON + base ON -> the CASCADE-uv1 composition; F2 =
# cascade OFF + base ON -> the binuv1 fall-through: the frames DIFFER exactly
# at the recorded shadow footprint - EVERY differing pixel: F2's B channel 255
# all-lit, F1's B channel 0 deep-shadow (the single-tap cascade factor is
# EXTREME - NO penumbra), hue channels IDENTICAL; plus the deep-extreme
# CONVERGENCE count - the R103 N3 pattern over the uv1 lane); bca-spots (the
# deep-shadow probe (0.3,0.8,0) reads BLACK EXACTLY + the deep-lit probe
# (-0.7,0.8,0) reads BLUE EXACTLY in BOTH frames); bca-gate-inert (uv1-less
# twin + base ON -> the white-literal INERT outcome (255,255,255) EXACTLY over
# the all-lit map - NEVER a uv0 landing); bca-det (twin determinism + no
# drift). The resize-capture participation witness (the dedicated bind group
# surviving TWO scene-resize rebuilds byte-identically) + the slot/atlas-
# sampler-path participations + the routing-precedence pins are pinned by
# host-depth-check.sh's SECTION BCA. The standing [gdg] lines above stay
# BYTE-IDENTICAL (measured diff against the pre-change capture).
grep -q "\[gdg\] bca-disc=true diff=400 deep=400 hue=400 conv=4224" "$WORK/gpu.out" || { echo "FAIL: GPU leg CASCADE-composition discrimination (shadow footprint / single-tap relationships / convergence)"; exit 1; }
grep -q "\[gdg\] bca-spots=true shadow=(0,0,0) lit-f1=(0,0,255) lit-f2=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg CASCADE-composition spot oracles (deep-shadow BLACK / deep-lit BLUE)"; exit 1; }
grep -q "\[gdg\] bca-gate-inert=true px=(255,255,255) vs-routed=9648" "$WORK/gpu.out" || { echo "FAIL: GPU leg CASCADE-composition mesh-gate INERT (white-literal, never uv0)"; exit 1; }
grep -q "\[gdg\] bca-det=true det-framediff=0 vs-route=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg CASCADE-composition determinism"; exit 1; }
grep -q "\[gdg\] bca-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg CASCADE+uv1 composition suite not green"; exit 1; }
# ---- Arc C part 21: USER+uv1 PRELUDE-CONTRACT EXTENSION witnesses (GPU leg) ----
# The shader arc's LAST deferred stage-knob composition post-R146 closed: the
# USER stage composes with uv1 routing via the EXTENDED prelude (the engine
# PROVIDES the uv1 interpolant + the UvcU@15 flags for the user shader to
# CONSUME - R144's feasibility matrix (e) realized as a prelude-contract
# extension) over the DEDICATED 14-entry layout (the MAIN binding order
# preserved - BiasU@5/MatU@6 - the binding-order hazard resolved by
# construction; the R143 silent-wrong class witnessed as RESOLVED by the P0
# probe's F3a pair). The registered user fragment IS the contract's documented
# shape (white-literal default; uvc.base_uv1 > 0.5 -> textureSample through
# i.uv1); the witness GLB is the R142 GDG_BU asset REUSED (glb_buc_data.blood
# sibling; no new asset). Carrier: UNLIT under PBR OFF, albedo WHITE + emission
# ZERO -> out = btex EXACTLY on both lanes. Oracles: buc-default (USER OFF +
# base OFF -> the stride-60 stream SPLITS down to the standard binary chain,
# which samples uv0 -> the LEFT half RED EXACTLY - the UNCHANGED default /
# absent-byte-identity anchor); buc-route (USER ON + base ON + gate pass ->
# the USER+uv1 lane's user fragment samples uv1 -> the RIGHT half BLUE
# EXACTLY, framediff > 0 vs default - the PROVIDED uv1 + UvcU consumed by the
# user's own code); buc-parity (USER OFF + base ON -> the binuv1 fall-through
# renders the SAME BLUE under the SAME carrier - the user-consumed frame and
# the engine-provided frame BYTE-IDENTICAL: the provision matches the
# semantics); buc-gate-inert (uv1-less twin + base ON + USER ON -> the user's
# documented gate skips the sample -> WHITE - NEVER a uv0 landing); buc-det
# (restore identity + twin determinism + no drift across the knob round-trip).
# The BINDING-ORDER TEETH (the biasu.bias/matuar byte-pair oracle through the
# production lane) + the resize-capture participation + the slot/atlas-sampler-
# path participations + the re-registration battery are pinned by host-depth-
# check.sh's SECTION BUC. The standing [gdg] lines above stay BYTE-IDENTICAL
# (measured diff against the pre-change capture).
grep -q "\[gdg\] buc-default=true px=(255,0,0)" "$WORK/gpu.out" || { echo "FAIL: GPU leg USER+uv1 default frame (uv0 RED anchor - unchanged default)"; exit 1; }
grep -q "\[gdg\] buc-route=true framediff=9248 px=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg USER+uv1 discrimination (user-consumed uv1 BLUE oracle / consumption)"; exit 1; }
grep -q "\[gdg\] buc-parity=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg USER+uv1 parity (user-consumed != engine-provided?)"; exit 1; }
grep -q "\[gdg\] buc-gate-inert=true px=(255,255,255) vs-routed=9248" "$WORK/gpu.out" || { echo "FAIL: GPU leg USER+uv1 mesh-gate INERT (white-literal, never uv0)"; exit 1; }
grep -q "\[gdg\] buc-det=true restore-framediff=0 det-framediff=0 vs-route=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg USER+uv1 restore identity + determinism"; exit 1; }
grep -q "\[gdg\] buc-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg USER+uv1 prelude-contract suite not green"; exit 1; }
# ---- Arc C part 25 GPU-lane SKINNED-AS-CASTER witnesses (native GPU leg) ----
# The shader arc's standing gap post-R150 ("skinned-as-caster (skin lane
# outside the shadow pass)"; the Godot skinned-mesh-shadow-casting parity
# item): the compute-written vout buffer binds as the vertex source DIRECTLY
# into the SHARED fragment-less depth-only shadow pipeline via
# nh3d_shadow_render_skin_3d. The census/determinism/moved claims are
# asserted in-binary; the moved-diff > 0 claim is re-derived here
# independently (shell-side arithmetic - a zero diff would mean the shadow
# map ignored the pose, i.e. a bind-pose/stale-vout consumption). The
# standing [gdg] lines above stay BYTE-IDENTICAL (additive-only greps).
grep -q "\[gdg\] skc-cast=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-as-caster cast census missing"; exit 1; }
grep -q "\[gdg\] skc-cast=true nonlit=[0-9]\+ depth-band=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-as-caster depth-band oracle"; exit 1; }
grep -q "\[gdg\] skc-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-as-caster determinism"; exit 1; }
SKCMD=$(sed -nE 's/^\[gdg\] skc-moved=true diff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$SKCMD" ] || { echo "FAIL: skc-moved diff line missing"; exit 1; }
[ "$SKCMD" -gt 0 ] || { echo "FAIL: skinned shadow map did not move with the pose (diff $SKCMD - bind-pose/stale-vout consumption?)"; exit 1; }
grep -q "\[gdg\] skc-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-as-caster suite not green"; exit 1; }
# ---- Arc C part 26 GPU-lane SKINNED CASCADE CASTER witnesses (native GPU leg) ----
# The shader arc's standing gap post-R151 ("the CASCADE range maps are NOT
# covered by this entry - a skinned cascade caster is a documented follow-up"):
# the compute-written vout buffer binds as the vertex source per cascade range
# into the SHARED fragment-less depth-only shadow pipeline via
# nh3d_shadow_cascade_render_skin_3d (per-range band view-proj + the vout
# vertex source). The two-range census (range 1 records the quad at its band
# depth; range 0 clips it ENTIRELY -> all-lit - the per-range band mapping's
# discrimination teeth) / determinism / moved claims are asserted in-binary;
# the moved-diff > 0 claim is re-derived here independently (shell-side
# arithmetic - a zero diff would mean the cascade map ignored the pose, i.e. a
# bind-pose/stale-vout consumption). The standing [gdg] lines above stay
# BYTE-IDENTICAL (additive-only greps).
grep -q "\[gdg\] skcd-cast=true nonlit=[0-9]\+ depth-band=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-caster range-1 cast census / depth-band oracle"; exit 1; }
grep -q "\[gdg\] skcd-r0lit=true nonlit=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-caster range-0 clip discrimination (a shared/wrong view-proj would draw the quad into range 0)"; exit 1; }
grep -q "\[gdg\] skcd-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-caster determinism"; exit 1; }
SKCDDIFF=$(sed -nE 's/^\[gdg\] skcd-moved=true diff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$SKCDDIFF" ] || { echo "FAIL: skcd-moved diff line missing"; exit 1; }
[ "$SKCDDIFF" -gt 0 ] || { echo "FAIL: skinned cascade map did not move with the pose (diff $SKCDDIFF - bind-pose/stale-vout consumption?)"; exit 1; }
grep -q "\[gdg\] skcd-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-caster suite not green"; exit 1; }
# ARC C PART 27 (skinned CASCADE consumption END-TO-END): the GPU-leg witness of
# the shader arc's documented seam post-R152 - a SKINNED mesh CASTS into the
# cascade range maps AND a receiver samples those cascade shadow maps through the
# cascade fragment variant (the skinned-caster -> cascade-RECEIVER modulation).
# THE P0 VERDICT: a WITNESS gap (both halves exist + are mechanically connected),
# NOT a capability gap - NO production code changes. The discrimination (deep-
# shadow probe BLACK EXACT = the skinned caster's cascade shadow reached the
# receiver; deep-lit probe BLUE EXACT) / absent byte-identity (the cascade reset
# flips the deep-shadow probe to BLUE while the deep-lit probe stays identical +
# the frame diff is nonzero) / determinism claims are asserted in-binary; the
# absent-framediff > 0 claim is re-derived here independently (shell-side
# arithmetic - a zero diff would mean the cascade reset did not remove the
# skinned caster's contribution). The standing [gdg] lines above stay
# BYTE-IDENTICAL (additive-only greps; measured diff vs the pre-change capture).
grep -q "\[gdg\] skecons-disc=true shadow=(0,0,0) lit=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-consumption discrimination (the skinned caster's cascade shadow did not reach the receiver)"; exit 1; }
SKEABSDIFF=$(sed -nE 's/^.*skecons-absent=true.*framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$SKEABSDIFF" ] || { echo "FAIL: skecons-absent framediff line missing"; exit 1; }
[ "$SKEABSDIFF" -gt 0 ] || { echo "FAIL: cascade reset did not remove the skinned caster's shadow (diff $SKEABSDIFF)"; exit 1; }
grep -q "\[gdg\] skecons-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-consumption determinism"; exit 1; }
grep -q "\[gdg\] skecons-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-consumption suite not green"; exit 1; }
# ARC C PART 28 (skinned CASCADE consumption - the skinned RECEIVER side): the
# GPU-leg witness of the capability the R153 gap-list TOP item deferred - the
# skin RENDER lane now CONSUMES the cascade shadow maps when the slot-0 cascade
# knob is ON (the per-range selection + crossfade mirroring fs_mesh_cascade
# VERBATIM over the DEDICATED 9-entry layout lane; the binary lane stays
# byte-identical with the knob OFF). The suite mirrors the SKE carrier with the
# RECEIVER moved from the MESH lane to the SKIN lane: a SKINNED mesh CASTS into
# the cascade range maps AND a SKINNED RECEIVER samples them through fs_skin_casc
# via nh3d_compute_skin_render_3d. The discrimination (deep-shadow probe BLACK
# EXACT = the skinned caster's cascade shadow reached the SKINNED receiver;
# deep-lit probe BLUE EXACT - CROSS-LEG IDENTITY with host-depth-check.sh
# SECTION SKL2: shadowed=(0,0,0) lit=(0,0,255) on both legs) / absent byte-
# identity (the cascade reset flips the deep-shadow probe to BLUE while the
# deep-lit probe stays identical + the frame diff is nonzero) / determinism
# claims are asserted in-binary; the absent-framediff > 0 claim is re-derived
# here independently (shell-side arithmetic - a zero diff would mean the cascade
# reset did not remove the skinned caster's contribution). The standing [gdg]
# lines above stay BYTE-IDENTICAL (additive-only greps; measured diff vs the
# pre-change capture).
grep -q "\[gdg\] sklcons-disc=true shadow=(0,0,0) lit=(0,0,255)" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-consumption (skin receiver) discrimination (the skinned caster's cascade shadow did not reach the SKINNED receiver)"; exit 1; }
SKLABSDIFF=$(sed -nE 's/^.*sklcons-absent=true.*framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$SKLABSDIFF" ] || { echo "FAIL: sklcons-absent framediff line missing"; exit 1; }
[ "$SKLABSDIFF" -gt 0 ] || { echo "FAIL: cascade reset did not remove the skinned caster's shadow (diff $SKLABSDIFF)"; exit 1; }
grep -q "\[gdg\] sklcons-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-consumption (skin receiver) determinism"; exit 1; }
grep -q "\[gdg\] sklcons-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg skinned-cascade-consumption (skin receiver) suite not green"; exit 1; }
# ---- Arc C seam (post-R155 mipgen consumption): GPU-lane MIPMAP witnesses ----
# The import arc's R155 chain artifact (GltfTex.mips + gltf_sampler_mip_pair)
# crosses the FFI boundary WHOLE: nh_upload_atlas_mips uploads level 0 + the
# generated levels into ONE multi-level texture (mipLevelCount = nlevels),
# making the part-13 sampler pair's mipmapFilter MEANINGFUL. Witnesses:
# mip-shape (the import-side chain shape: six floor-halving levels 32x32..1x1,
# element-wise byte counts - EXACT); mip-upload (the real concatenated chain:
# rc 1 + the 21844-byte payload + 7 levels - EXACT arithmetic); mip-lod (the
# EXACT LOD-selection oracle: a hand-built SOLID-COLOR chain under the
# NEAREST-across-levels bridge at LOD 3.0 samples level 3 YELLOW at every
# probe while the UNCHANGED single-level entry reads level 0 RED under the
# SAME enums - the mipmapFilter inertness twin; the frames DIFFER - a dropped
# chain upload collapses them identical); mip-pair (the PAIR discrimination
# at fractional LOD ~= 3.25: NEAREST-across-levels reads level 3 BLACK
# EXACTLY - convention-independent; LINEAR-across-levels blends the L3/L4
# endpoints to a STRICTLY INTERMEDIATE value - the exact blend byte carries
# the backend's convention so only the band is pinned here; the frames DIFFER
# - a broken pair mapping collapses them identical); mip-det (twin-render
# identity). The rejection battery + dimension-derivation teeth + the
# nlevels-1 neutrality-by-construction pin live in host-depth-check.sh's
# SECTION MI. The standing [gdg] lines above stay BYTE-IDENTICAL (measured
# diff against the pre-change capture; additive-only greps).
grep -q "\[gdg\] mip-shape=true mips=6" "$WORK/gpu.out" || { echo "FAIL: GPU leg mipmap import-side chain shape (six floor-halving levels)"; exit 1; }
grep -q "\[gdg\] mip-upload=true rc=1 bytes=21844 levels=7" "$WORK/gpu.out" || { echo "FAIL: GPU leg real-chain upload (rc / 21844-byte payload / 7 levels)"; exit 1; }
grep -q "\[gdg\] mip-lod=true probe=(255,255,0) probe2=(255,255,0) ctrl=(255,0,0)" "$WORK/gpu.out" || { echo "FAIL: GPU leg LOD-selection exact oracle (level 3 YELLOW minified / level 0 RED single-level control)"; exit 1; }
MIPLODFD=$(sed -nE 's/^\[gdg\] mip-lod=true.*framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$MIPLODFD" ] || { echo "FAIL: mip-lod framediff line missing"; exit 1; }
[ "$MIPLODFD" -gt 0 ] || { echo "FAIL: chain frame collapsed onto the single-level control (framediff $MIPLODFD - levels not consumed?)"; exit 1; }
grep -q "\[gdg\] mip-pair=true nearest=(0,0,0) linear=" "$WORK/gpu.out" || { echo "FAIL: GPU leg pair discrimination (NEAREST-across-levels BLACK exact oracle)"; exit 1; }
MIPPAIR=$(sed -nE 's/^\[gdg\] mip-pair=true nearest=\(0,0,0\) linear=\(([0-9]+),([0-9]+),([0-9]+)\) framediff=([0-9]+).*$/\1 \2 \3 \4/p' "$WORK/gpu.out")
[ -n "$MIPPAIR" ] || { echo "FAIL: mip-pair linear/framediff line missing"; exit 1; }
read MIPR MIPG MIPB MIPFD <<MIPEOF
$MIPPAIR
MIPEOF
[ "$MIPR" -gt 0 ] && [ "$MIPR" -lt 255 ] && [ "$MIPG" -gt 0 ] && [ "$MIPG" -lt 255 ] && [ "$MIPB" -gt 0 ] && [ "$MIPB" -lt 255 ] || { echo "FAIL: LINEAR-across-levels probe not strictly intermediate ($MIPPAIR - pair mapping not consumed?)"; exit 1; }
[ "$MIPFD" -gt 0 ] || { echo "FAIL: NEAREST and LINEAR across-levels frames identical (framediff $MIPFD - mipmapFilter inert?)"; exit 1; }
grep -q "\[gdg\] mip-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg mipmap determinism"; exit 1; }
grep -q "\[gdg\] mip-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg mipmap suite not green"; exit 1; }
# ---- Arc C/A seam (post-R156 hostmip SECOND consumer): GPU-lane SLOT-LANE MIPMAP witnesses ----
# R156 closed the mipmap seam for the BASE atlas; this closes it for the SLOT
# textures: nh3d_set_slot_texture_mips_3d uploads ONE per-kind slot texture
# WITH its full chain (the upload core lives ONCE in render3d_common.c - the
# entry delegates to nh3d_upload_atlas_chain), which makes the part-13 slot
# sampler pair's mipmapFilter MEANINGFUL on the slot bindings. Witnesses:
# slotmip-import (the UV scene's EMI slot record carries six floor-halving
# levels 32x32..1x1 - element-wise byte counts, EXACT); slotmip-upload (the
# real concatenated chain through the NEW slot entry: rc 0 + the 21844-byte
# payload + 7 levels - EXACT arithmetic); slotmip-lod (the EMI-unlit carrier:
# BLACK albedo zeroes the atlas term, so out = emission x emi_texel = the EMI
# texel EXACTLY; the minified quad samples level 3 YELLOW under the 9984 slot-
# sampler bridge, while the UNCHANGED single-level slot setter reads level 0
# RED under the SAME enums - the frames DIFFER, a dropped chain upload
# collapses them identical). The rejection battery + the nlevels-1 neutrality
# twin live in host-depth-check.sh's SECTION SMI. The standing [gdg] lines
# above stay BYTE-IDENTICAL (additive-only greps).
grep -q "\[gdg\] slotmip-import=true dims=64x64 mips=6" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot-mip import-side chain shape (the EMI slot texture carries six floor-halving levels)"; exit 1; }
grep -q "\[gdg\] slotmip-upload=true rc=0 bytes=21844 levels=7" "$WORK/gpu.out" || { echo "FAIL: GPU leg real-chain slot upload (rc / 21844-byte payload / 7 levels)"; exit 1; }
grep -q "\[gdg\] slotmip-lod=true probe=(255,255,0) probe2=(255,255,0) ctrl=(255,0,0)" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot LOD-selection exact oracle (level 3 YELLOW minified / level 0 RED single-level control)"; exit 1; }
SLODFD=$(sed -nE 's/^\[gdg\] slotmip-lod=true.*framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$SLODFD" ] || { echo "FAIL: slotmip-lod framediff line missing"; exit 1; }
[ "$SLODFD" -gt 0 ] || { echo "FAIL: slot chain frame collapsed onto the single-level control (framediff $SLODFD - slot levels not consumed?)"; exit 1; }
grep -q "\[gdg\] slotmip-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg slot-mip suite not green"; exit 1; }
# ARC A PART 55 (FORCED-MINIFICATION FIDELITY - THE TOOTH-B OBSERVABILITY
# CLOSURE, the last open mipmap item): the R181/R194 routed payloads'
# byte-identity bars cannot distinguish chain-uploaded from single-level at
# their witnesses' low LOD (~0.94 texels/px -> level 0 always selected under
# NEAREST-mipmap), so the chains' CONTENTS (levels 1..N) were never sampled
# - teeth-path liveness + fail-closed validation only. THIS suite forces
# minification over GENERATED chain contents. forcemip-gen (the CPU-side
# content oracle: a one-texel black/white checker crosses the PURE production
# generator and EVERY texel of the six-level chain equals (128,128,128,255) -
# level 1 = round_half_up(510/4) = 128 per channel, deeper levels box-filter
# a uniform 128 back to 128 - the prediction derives from the payload
# structure + the generator's pinned rounding, never from the chain data
# itself). forcemip-lod (the GPU-side content sample: the checker uploads
# through the R194 hand-built production lane under the 9984 bridge at LOD
# 3.0 EXACTLY and the three probes read the GENERATED chain's level-3 content
# (128,128,128) EXACTLY - position-independent, every level uniform - while
# the UNCHANGED single-level entry reads the checker's own palette (pure
# black/white; the exact clamp-edge texel is backend-convention-dependent so
# the oracle pins palette purity) and the frames DIFFER - shell-side
# re-derived > 0: a dropped chain upload collapses them identical).
# forcemip-inert (the routed-payload content-inertness: the RP scene's REAL
# imported 64x64 quadrant texture rides the R181 bridge production lane
# through a centered 32x32-pixel quad -> LOD 1.0 EXACTLY; the four
# quadrant-center probes - integer texel mapping, convention-independent -
# read the exact GD2 vocabulary colors AND the chained frame stays
# BYTE-IDENTICAL to the single-level control - shell-side re-derived == 0:
# the routed payloads' chains are content-inert under genuine minification,
# the byte-identity bars' premise witnessed rather than assumed).
grep -q "\[gdg\] forcemip-gen=true levels=6 bad=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg forced-minification generated-chain content oracle (six levels, every texel (128,128,128,255))"; exit 1; }
grep -q "\[gdg\] forcemip-lod=true probe=(128,128,128) probe2=(128,128,128) probe3=(128,128,128) ctrl=.*ctrl-pure=true" "$WORK/gpu.out" || { echo "FAIL: GPU leg forced-minification content sample (level 3 (128,128,128) at LOD 3.0 / single-level control palette purity)"; exit 1; }
FMFD=$(sed -nE 's/^\[gdg\] forcemip-lod=true.*framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$FMFD" ] || { echo "FAIL: forcemip-lod framediff line missing"; exit 1; }
[ "$FMFD" -gt 0 ] || { echo "FAIL: chain frame collapsed onto the single-level control (framediff $FMFD - generated chain contents not consumed?)"; exit 1; }
grep -q "\[gdg\] forcemip-inert=true tl=(200,40,40) tr=(40,160,60) bl=(40,80,200) br=(200,180,40)" "$WORK/gpu.out" || { echo "FAIL: GPU leg routed-payload quadrant oracles under forced minification (GD2 vocabulary colors at LOD 1.0)"; exit 1; }
FMFD2=$(sed -nE 's/^\[gdg\] forcemip-inert=true.*framediff=([0-9]+).*$/\1/p' "$WORK/gpu.out")
[ -n "$FMFD2" ] || { echo "FAIL: forcemip-inert framediff line missing"; exit 1; }
[ "$FMFD2" -eq 0 ] || { echo "FAIL: routed-payload chain NOT content-inert under forced minification (framediff $FMFD2 - the mip-invariance premise broken?)"; exit 1; }
grep -q "\[gdg\] forcemip-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg forced-minification suite not green"; exit 1; }
# ---- Arc C deepening part 30 (skin-lane PCF variants - INDIVIDUAL witnesses): GPU-leg witnesses ----
# The verification gap the R156 skinpcf arc recorded: the three non-opaque skin
# PCF VARIANTS (alpha / uv1 / alpha-uv1) were compiled + routed but witnessed
# only collectively (SKM exercised the OPAQUE variant). THIS suite witnesses
# EACH variant's PCF CONSUMPTION end-to-end over the dedicated 8-entry PCF lane:
# skmvar-alpha-disc (the coverage composition riding the output alpha THROUGH
# the tap average: deep-shadow B==2 EXACTLY + deep-lit B==193 EXACTLY - the
# closed-form src-over over the (0.012,0.012,0.024) clear; CROSS-LEG IDENTITY
# with host-depth-check.sh SECTION SKN2's blk/lit classes); skmvar-alpha-ab (the
# A/B discrimination: PCF ON vs OFF differ at the penumbra band and EVERY
# differing pixel is binary-EXTREME {2,193} + PCF-STRICTLY-INTERMEDIATE - the
# shell re-derives diff > 0 AND mid == diff independently); skmvar-uv1-disc (the
# uv1-routed atlas sample multiplying the albedo UNDER the tap average: PURE-GRAY
# (0,0,0)/(128,128,128) EXACTLY - CROSS-LEG IDENTITY with SKN3; the uv0 teeth:
# a misroute reads (255,0,0)-family, NOT pure gray); skmvar-uv1-ab (extremes
# {0,128}); skmvar-auv1-disc (BOTH dimensions composing: B==3/B==67 EXACTLY -
# CROSS-LEG IDENTITY with SKN4); skmvar-auv1-ab (extremes {3,67}); skmvar-det
# (the full chain re-run byte-identical). The closed-form split oracles + the
# refusal battery live in host-depth-check.sh's SECTION SKN. The standing [gdg]
# lines above stay BYTE-IDENTICAL (additive-only greps).
grep -q "\[gdg\] skmvar-alpha-disc=true shadow=(1,1,2) lit=(1,1,193)" "$WORK/gpu.out" || { echo "FAIL: GPU leg skin-PCF alpha variant discrimination (the coverage composition did not ride the PCF tap average - an alpha-ignoring routing reads B==0/255)"; exit 1; }
SKMAAB=$(sed -nE 's/^\[gdg\] skmvar-alpha-ab=true diff=([0-9]+) mid=([0-9]+).*$/\1 \2/p' "$WORK/gpu.out")
[ -n "$SKMAAB" ] || { echo "FAIL: skmvar-alpha-ab line missing"; exit 1; }
read SKMAD SKMAM <<SKMAEOF
$SKMAAB
SKMAEOF
[ "$SKMAD" -gt 0 ] || { echo "FAIL: alpha A/B diff zero (the alpha-PCF frame collapsed onto the alpha-binary frame - the tap average inert?)"; exit 1; }
[ "$SKMAM" = "$SKMAD" ] || { echo "FAIL: alpha A/B mid ($SKMAM) != diff ($SKMAD) - a differing pixel was not binary-extreme + PCF-intermediate"; exit 1; }
grep -q "\[gdg\] skmvar-uv1-disc=true shadow=(0,0,0) lit=(128,128,128)" "$WORK/gpu.out" || { echo "FAIL: GPU leg skin-PCF uv1 variant discrimination (the uv1-routed albedo did not multiply the PCF tap average - a uv0 misroute reads (255,0,0)-family)"; exit 1; }
SKMUAB=$(sed -nE 's/^\[gdg\] skmvar-uv1-ab=true diff=([0-9]+) mid=([0-9]+).*$/\1 \2/p' "$WORK/gpu.out")
[ -n "$SKMUAB" ] || { echo "FAIL: skmvar-uv1-ab line missing"; exit 1; }
read SKMUD SKMUM <<SKMUEOF
$SKMUAB
SKMUEOF
[ "$SKMUD" -gt 0 ] || { echo "FAIL: uv1 A/B diff zero (the uv1-PCF frame collapsed onto the uv1-binary frame - the tap average inert?)"; exit 1; }
[ "$SKMUM" = "$SKMUD" ] || { echo "FAIL: uv1 A/B mid ($SKMUM) != diff ($SKMUD) - a differing pixel was not binary-extreme + PCF-intermediate"; exit 1; }
grep -q "\[gdg\] skmvar-auv1-disc=true shadow=(2,2,3) lit=(2,2,67)" "$WORK/gpu.out" || { echo "FAIL: GPU leg skin-PCF alpha-uv1 variant discrimination (BOTH dimensions did not compose over the PCF tap average - a uv1-ignoring selection reads B==3 everywhere)"; exit 1; }
SKMUHAB=$(sed -nE 's/^\[gdg\] skmvar-auv1-ab=true diff=([0-9]+) mid=([0-9]+).*$/\1 \2/p' "$WORK/gpu.out")
[ -n "$SKMUHAB" ] || { echo "FAIL: skmvar-auv1-ab line missing"; exit 1; }
read SKMHD SKMHM <<SKMHEOF
$SKMUHAB
SKMHEOF
[ "$SKMHD" -gt 0 ] || { echo "FAIL: alpha-uv1 A/B diff zero (the alpha-uv1-PCF frame collapsed onto the alpha-uv1-binary frame - the tap average inert?)"; exit 1; }
[ "$SKMHM" = "$SKMHD" ] || { echo "FAIL: alpha-uv1 A/B mid ($SKMHM) != diff ($SKMHD) - a differing pixel was not binary-extreme + PCF-intermediate"; exit 1; }
grep -q "\[gdg\] skmvar-det=true framediff=0" "$WORK/gpu.out" || { echo "FAIL: GPU leg skin-PCF variant determinism"; exit 1; }
grep -q "\[gdg\] skmvar-witnesses green" "$WORK/gpu.out" || { echo "FAIL: GPU leg skin-PCF variant suite not green"; exit 1; }
grep -q "\[gdg\] checks green" "$WORK/gpu.out" || { echo "FAIL: GPU leg not green"; exit 1; }

echo "gltf-demo check: native + wasip1 all green (BMP byte identity across legs, incl. the KHR, CUBICSPLINE, MATERIAL-LANE and RENDERING-FIDELITY scenes) + GPU leg green (upload -> sampled render + ROUND-134 material witnesses: degenerate/bridge/albedo/emission/unlit/determinism + ROUND-135 alpha blending + PBR MR witnesses: canvas/import/oracle/opaque-parity/det/refusal/mr-ignore/mr-consumes + ARC-C-PART-11 slot-texture witnesses: import/fields/neutrality/bridge/occ-emi-mr-exact-oracles/det/nrm-lift/refusal + ARC-C-PART-12 TANGENT witnesses: import/fields/flatten/inertness + NRM consumption: flat-identity/tilt/scale/mirror/absent/gate-fallback/det + ARC-C-PART-13 SAMPLER witnesses: import/enums/neutral/repeat/filter/mirror/det/refuse + ARC-C-PART-14 MULTI-UV witnesses: import/fields/flatten/bridge/inertness/route-oracle/restore/det/refuse/k1-lift + ARC-C-PART-15 COMPOSED tan+uv1 witnesses: import/fields/flatten/bridge/frameA-oracle/composed-oracle+consumption/restore/k1-lift/refuse/det + ARC-C-PART-16 BASECOLOR-TEXCOORD witnesses: import/fields/flatten/default-white/route-blue/gate-inert/restore-det + ARC-C-PART-17 BINARY-BASE-UV1 witnesses: default-red/route-blue/gate-inert-white/restore-det + ARC-C-PART-18 ALPHA+MRT COMPOSITION witnesses: alpha-default/alpha-route/gate-inert-canvas-pair/det/mrt-route/mrt-gate-inert + ARC-C-PART-19 PCF+UV1 COMPOSITION witnesses: disc-penumbra-band/gate-inert-white/det + ARC-C-PART-20 CASCADE+UV1 COMPOSITION witnesses: disc-shadow-footprint/spots/gate-inert-white/det + ARC-C-PART-21 USER+UV1 PRELUDE-CONTRACT witnesses: default-red/route-blue/parity-byte-identical/gate-inert-white/det + ARC-C/A-SLOTMIP slot-lane mipmap witnesses: import/upload/lod-exact-oracle + ARC-C-PART-30 SKIN-PCF-VARIANT witnesses: alpha/uv1/alpha-uv1 individual disc+ab+det + ARC-A-PART-54 NRM-SLOT-SAMPLER witnesses: bridge-rc/enums/neutral + ARC-A-PART-55 FORCEMIP forced-minification fidelity witnesses: gen-content-exact/lod-sample-exact/content-inert-byte-identical)"
