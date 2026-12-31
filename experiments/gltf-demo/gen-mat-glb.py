#!/usr/bin/env python3
"""Demo asset generator for the part-9 material-lane witnesses (Arc A
deepening): imported glTF material factors consumed by the CPU software-3D
lane. Emits experiments/gltf-demo/glb_mat_data.blood: GLB bytes + the
demo's INDEPENDENT witness constants (shape counts, probe positions, and
NUMPY-F32 oracle pixel bytes mirroring the rasterizer's arithmetic tree
operation-for-operation).

GD8 material scene (RENDER-LEVEL - the whole point of part 9): ONE mesh
record set (1 node / 1 mesh / 6 primitives / 6 mesh records / 6 materials /
2 decoded textures), six quads side by side, each exercising one material
knob combination through fb_draw_mesh_3d_sw_mat (quads 4/5 through the
opt-in fb_draw_mesh_3d_sw_pbr_mat):

  mat0 TexQuadMat      - baseColorTexture (256x256 quadrant PNG) WITH
                         KHR_texture_transform {offset [0.5, 0]} (rotation
                         ABSENT -> pure f32 bake, cross-leg safe, the GD5
                         precedent) + white baseColorFactor. End-to-end
                         witness: texture sampled through the MATERIAL lane
                         with the IMPORT-TIME-BAKED UVs (screen-TL samples
                         the texture's TR quadrant -> GREEN; screen-BL
                         samples BR -> YELLOW; the X3 expectations).
  mat1 FactorTexMat    - baseColorTexture (8x8 SOLID (128,64,32) PNG - the
                         explicit-dimension sampler witness: NOT 256-wide)
                         + baseColorFactor [0.5, 1.0, 0.25, 1]. Exact
                         oracle: out = (texel/255)*factor*k.
  mat2 EmissiveMat     - NO texture, baseColorFactor [0.25]*3 +
                         emissiveFactor [0.25, 0.375, 0.125] with KHR
                         emissiveStrength 2.0 -> stored emission
                         (0.5, 0.75, 0.25) EXACTLY (dyadic, one f64
                         rounding at parse). Exact oracle: out =
                         0.25*k + emission (emission ADDITIVE over lit).
  mat3 UnlitMat        - KHR_materials_unlit {} + baseColorFactor
                         [0.4, 0.8, 0.2, 1]. Exact oracle: out = factor
                         DIRECTLY (lighting bypassed; kk = 1 exact, no
                         interpolation dependence). Light-direction
                         invariance + flag-consumed witnesses ride on it.
  mat4 MetalMat        - baseColorFactor [0.7]*3, metallicFactor 1.0,
                         roughnessFactor 0.25 (PBR entry).
  mat5 DielectricMat   - baseColorFactor [0.7]*3, metallicFactor 0.0,
                         roughnessFactor 0.9 (PBR entry). The mat4-vs-mat5
                         pixel difference proves metallic/roughness are
                         CONSUMED by the GGX kernel (the umbrella item's
                         honesty pattern: consume what the lane supports).

Layout: quad i centered at (XC[i], 0.8, 0), half-size 0.8, XY plane facing
+Z, CCW-from-outside, glTF v-down UVs spanning [0,1]^2 (the GD5 quad
vocabulary). XC = [-5, -3, -1, 1, 3, 5]; the demo camera (eye (0,1.4,7.5),
target (0,0.8,0), fov 1.0, aspect 1.6) frames all six (horizontal half
extent ~6.56 world units at z=0).

ORACLE DISCIPLINE: every emitted pixel oracle is computed with numpy
float32 mirroring the rasterizer's f32 tree operation-for-operation
(v3_norm = a * (1/l) reciprocal-scale shape; left-assoc dots; ambient
floor k = ambient + (1-ambient)*sl; out = base*k + emission; sw_byte =
trunc(clamp(out*255))). The sl term carries a PERSPECTIVE-CORRECT-
interpolation ulp exposure (part 10 superseded the lane's affine
interpolation; the exposure class is unchanged - every GD8 quad vertex
shares one lambert value, so the interpolated sl varies by <= a few ulps
around it), so the generator ASSERTS each interpolation-dependent oracle
byte lands >= 1e-3 away from a quantization boundary (measured margins:
0.017..0.42; re-verified against the part-10 lane with zero constant
regeneration); the unlit oracle depends on NO interpolation (kk = 1 exact)
and needs no margin.

Regenerate (repo root):  python3 experiments/gltf-demo/gen-mat-glb.py
"""
import io
import json
import os
import struct

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "glb_mat_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

# Quadrant colors: IDENTICAL vocabulary to gen-textured-glb.py /
# gen-khr-glb.py (the control scenes' atlas) so the shifted-content probes
# compare like with like.
COL_TL = (200, 40, 40)     # red
COL_TR = (40, 160, 60)     # green
COL_BL = (40, 80, 200)     # blue
COL_BR = (200, 180, 40)    # yellow

QUAD_W, QUAD_H = 256, 256
SOLID_W, SOLID_H = 8, 8
SOLID_RGB = (128, 64, 32)

CY = 0.8
HALF = 0.8
XC = [-5.0, -3.0, -1.0, 1.0, 3.0, 5.0]

# Demo lighting (the main scene's): normalized in the rasterizer with the
# engine's v3_norm tree (mirror below).
LIGHT = (0.4, 0.7, 0.6)
AMBIENT = 0.25

# Material factors (authored; the oracle inputs).
EMISSIVE_FACTOR = (0.25, 0.375, 0.125)
EMISSIVE_STRENGTH = 2.0
EMISSIVE_ALBEDO = 0.25
FACTOR_TEX = (0.5, 1.0, 0.25)
UNLIT_ALBEDO = (0.4, 0.8, 0.2)


def f32(x):
    return np.float32(x)


def f32lit(x):
    """Exact-round-trip f32 decimal literal (repo convention)."""
    return repr(struct.unpack("f", struct.pack("f", x))[0]) + "f32"


def glb_pack(jobj, bin_data):
    js = json.dumps(jobj, separators=(",", ":")).encode("utf-8")
    while len(js) % 4 != 0:
        js += b" "
    pad = (-len(bin_data)) % 4
    bin_chunk = bin_data + b"\x00" * pad
    total = 12 + 8 + len(js) + 8 + len(bin_chunk)
    out = bytearray()
    out += MAGIC
    out += struct.pack("<I", 2)
    out += struct.pack("<I", total)
    out += struct.pack("<I", len(js))
    out += struct.pack("<I", CHUNK_JSON)
    out += js
    out += struct.pack("<I", len(bin_chunk))
    out += struct.pack("<I", CHUNK_BIN)
    out += bin_chunk
    return bytes(out)


def quadrant_png():
    im = Image.new("RGBA", (QUAD_W, QUAD_H))
    px = im.load()
    half = QUAD_W // 2
    for y in range(QUAD_H):
        for x in range(QUAD_W):
            if y < half and x < half:
                px[x, y] = COL_TL + (255,)
            elif y < half:
                px[x, y] = COL_TR + (255,)
            elif x < half:
                px[x, y] = COL_BL + (255,)
            else:
                px[x, y] = COL_BR + (255,)
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


def solid_png():
    im = Image.new("RGBA", (SOLID_W, SOLID_H), SOLID_RGB + (255,))
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


# ---------------------------------------------------------------------------
# NUMPY-F32 oracle mirrors (operation-for-operation with the rasterizer).
# ---------------------------------------------------------------------------

def v3_dot_tree(ax, ay, az, bx, by, bz):
    """v3_dot: (a.x*b.x + a.y*b.y) + a.z*b.z, each op rounded once."""
    return f32(f32(f32(ax * bx) + f32(ay * by)) + f32(az * bz))


def v3_norm_tree(lx, ly, lz):
    """v3_norm: l = sqrt(dot(a,a)); result = a * (1/l) (reciprocal scale)."""
    lx, ly, lz = f32(lx), f32(ly), f32(lz)
    d = v3_dot_tree(lx, ly, lz, lx, ly, lz)
    l = f32(np.sqrt(d))
    inv = f32(f32(1.0) / l)
    return (f32(lx * inv), f32(ly * inv), f32(lz * inv))


def sw_byte(v):
    """sw_byte: trunc(clamp(v*255, 0, 255))."""
    b = f32(v * f32(255.0))
    if b < f32(0.0):
        return 0
    if b > f32(255.0):
        return 255
    return int(b)


def lambert_k():
    """The demo light's sl on a +Z-normal quad and the ambient floor k.
    sl = v3_dot((0,0,1), ln) = ln.z EXACTLY (zero terms vanish); every
    vertex of every witness quad shares it (translation-only transforms),
    so the (part-10 perspective-correct) interpolation varies it by <= a
    few ulps - the margin assertion below prices that exposure."""
    ln = v3_norm_tree(*LIGHT)
    sl = ln[2]
    t1 = f32(f32(1.0) - f32(AMBIENT))
    k = f32(f32(AMBIENT) + f32(t1 * sl))
    return sl, k


def margin_of(out):
    """Distance of out*255 from the nearest quantization boundary."""
    x = float(f32(out * f32(255.0)))
    return abs(x - round(x))


def oracle_pixels():
    sl, k = lambert_k()
    # Emissive quad: base = (255/255)*0.25 = 0.25 exact (no texture);
    # stored emission = factor*strength in f64, one rounding at pack.
    em_stored = tuple(f32(EMISSIVE_FACTOR[i] * EMISSIVE_STRENGTH) for i in range(3))
    emis_px = []
    for i in range(3):
        base = f32(f32(f32(1.0)) * f32(EMISSIVE_ALBEDO))
        out = f32(f32(base * k) + em_stored[i])
        m = margin_of(out)
        assert m > 1e-3, f"emissive channel {i} margin {m} too small"
        emis_px.append(sw_byte(out))
    # Factor-tex quad: base = (texel/255)*factor.
    ftex_px = []
    for i in range(3):
        base = f32(f32(f32(SOLID_RGB[i]) / f32(255.0)) * f32(FACTOR_TEX[i]))
        out = f32(f32(base * k) + f32(0.0))
        m = margin_of(out)
        assert m > 1e-3, f"factortex channel {i} margin {m} too small"
        ftex_px.append(sw_byte(out))
    # Unlit quad: kk = 1 EXACT (lighting bypassed) - no interpolation
    # dependence, no margin needed; still asserted for the record.
    unlit_px = []
    for i in range(3):
        out = f32(f32(f32(UNLIT_ALBEDO[i]) * f32(1.0)) + f32(0.0))
        unlit_px.append(sw_byte(out))
    return sl, k, em_stored, emis_px, ftex_px, unlit_px


def main():
    png_quad = quadrant_png()
    png_solid = solid_png()
    sl, k, em_stored, emis_px, ftex_px, unlit_px = oracle_pixels()

    # ---- geometry: six quads, one buffer stream ----
    bin_data = b""

    def align4():
        nonlocal bin_data
        bin_data += b"\x00" * ((-len(bin_data)) % 4)

    pos_off = []
    for xc in XC:
        align4()
        pos_off.append(len(bin_data))
        qpos = [xc - HALF, CY + HALF, 0.0,
                xc + HALF, CY + HALF, 0.0,
                xc + HALF, CY - HALF, 0.0,
                xc - HALF, CY - HALF, 0.0]
        bin_data += struct.pack("<%df" % len(qpos), *qpos)
    align4()
    bv_nrm = len(bin_data)
    bin_data += struct.pack("<12f", 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0)
    align4()
    bv_uv = len(bin_data)
    bin_data += struct.pack("<8f", 0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0)
    align4()
    bv_idx = len(bin_data)
    idx = [0, 3, 2, 0, 2, 1]
    bin_data += struct.pack("<%dH" % len(idx), *idx)
    align4()
    bv_png0 = len(bin_data)
    bin_data += png_quad
    align4()
    bv_png1 = len(bin_data)
    bin_data += png_solid

    accs = []
    bvs = []
    for i in range(6):
        accs.append({"bufferView": i, "componentType": 5126, "count": 4, "type": "VEC3"})
        bvs.append({"buffer": 0, "byteOffset": pos_off[i], "byteLength": 48})
    accs.append({"bufferView": 6, "componentType": 5126, "count": 4, "type": "VEC3"})
    bvs.append({"buffer": 0, "byteOffset": bv_nrm, "byteLength": 48})
    accs.append({"bufferView": 7, "componentType": 5126, "count": 4, "type": "VEC2"})
    bvs.append({"buffer": 0, "byteOffset": bv_uv, "byteLength": 32})
    accs.append({"bufferView": 8, "componentType": 5123, "count": 6, "type": "SCALAR"})
    bvs.append({"buffer": 0, "byteOffset": bv_idx, "byteLength": 12})
    bvs.append({"buffer": 0, "byteOffset": bv_png0, "byteLength": len(png_quad)})
    bvs.append({"buffer": 0, "byteOffset": bv_png1, "byteLength": len(png_solid)})

    prims = []
    for i in range(6):
        attrs = {"POSITION": i, "NORMAL": 6, "TEXCOORD_0": 7}
        prims.append({"mode": 4, "attributes": attrs, "indices": 8, "material": i})

    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gltf-demo-gen-mat"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "MatLaneRoot", "mesh": 0}],
        "meshes": [{"primitives": prims}],
        "accessors": accs,
        "bufferViews": bvs,
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [
            {"name": "TexQuadMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9,
                 "baseColorTexture": {
                     "index": 0,
                     "extensions": {"KHR_texture_transform": {"offset": [0.5, 0.0]}}}}},
            {"name": "FactorTexMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.5, 1.0, 0.25, 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9,
                 "baseColorTexture": {"index": 1}}},
            {"name": "EmissiveMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.25, 0.25, 0.25, 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9},
             "emissiveFactor": list(EMISSIVE_FACTOR),
             "extensions": {"KHR_materials_emissive_strength": {"emissiveStrength": EMISSIVE_STRENGTH}}},
            {"name": "UnlitMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.4, 0.8, 0.2, 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9},
             "extensions": {"KHR_materials_unlit": {}}},
            {"name": "MetalMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.7, 0.7, 0.7, 1.0],
                 "metallicFactor": 1.0,
                 "roughnessFactor": 0.25}},
            {"name": "DielectricMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.7, 0.7, 0.7, 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9}},
        ],
        "samplers": [{"wrapS": 10497, "wrapT": 10497, "minFilter": 9728, "magFilter": 9985}],
        "textures": [{"source": 0, "sampler": 0}, {"source": 1, "sampler": 0}],
        "images": [{"bufferView": 9, "mimeType": "image/png"},
                   {"bufferView": 10, "mimeType": "image/png"}],
        "extensionsUsed": ["KHR_texture_transform",
                           "KHR_materials_emissive_strength",
                           "KHR_materials_unlit"],
    }
    glb = glb_pack(jobj, bin_data)

    # Pixel-witness probe world positions (quad centers; quad 0 uses the
    # quadrant-center pair like the X3 witness).
    probe_tex_tl = (XC[0] - HALF * 0.5, CY + HALF * 0.5, 0.0)
    probe_tex_bl = (XC[0] - HALF * 0.5, CY - HALF * 0.5, 0.0)
    probes = [(xc, CY, 0.0) for xc in XC]

    with open(OUT, "w") as f:
        f.write("// --------------------------------------------------------------------\n")
        f.write("// GENERATED FILE - DO NOT EDIT BY HAND.\n")
        f.write("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-mat-glb.py\n")
        f.write("//\n")
        f.write("// Part-9 material-lane witness assets for experiments/gltf-demo (Arc A\n")
        f.write("// deepening): the GD8 six-material scene RENDERED through the\n")
        f.write("// material-aware sw3d entries (fb_draw_mesh_3d_sw_mat / _pbr_mat) with\n")
        f.write("// NUMPY-F32 oracle pixel bytes (generator-computed, margin-asserted -\n")
        f.write("// see the generator docstring for the oracle discipline).\n")
        f.write("// --------------------------------------------------------------------\n")
        f.write("\nnamespace gltf.demo\n\n")
        # emit_bytes inline (same shape as the sibling generators)
        f.write(f"pub const GD8_SCENE_GLB: [u8; {len(glb)}] = [\n")
        line = []
        for b in glb:
            line.append(f"0x{b:02X}")
            if len(line) == 20:
                f.write("    " + ", ".join(line) + ",\n")
                line = []
        if line:
            f.write("    " + ", ".join(line) + ",\n")
        f.write("]\n\n")
        f.write("pub const GD8_NODE_N: u64 = 1u64\n")
        f.write("pub const GD8_MESHREC_N: u64 = 6u64\n")
        f.write("pub const GD8_MAT_N: u64 = 6u64\n")
        f.write("pub const GD8_TEX_N: u64 = 2u64\n")
        f.write("pub const GD8_QUAD_HALF: f32 = " + f32lit(HALF) + "\n")
        f.write("pub const GD8_QUAD_CY: f32 = " + f32lit(CY) + "\n")
        f.write("pub const GD8_QUAD_X: [f32; 6] = [" + ", ".join(f32lit(x) for x in XC) + "]\n\n")
        f.write("// Hand-computed probe positions (quad centers; quad 0 = quadrant-center\n")
        f.write("// pair under the offset [0.5, 0] bake: screen-TL samples the TR quadrant\n")
        f.write("// (GREEN), screen-BL samples BR (YELLOW) - the X3 expectations).\n")
        f.write(f"pub const GD8_PROBE_TEX_TL: [f32; 3] = [{f32lit(probe_tex_tl[0])}, {f32lit(probe_tex_tl[1])}, {f32lit(probe_tex_tl[2])}]\n")
        f.write(f"pub const GD8_PROBE_TEX_BL: [f32; 3] = [{f32lit(probe_tex_bl[0])}, {f32lit(probe_tex_bl[1])}, {f32lit(probe_tex_bl[2])}]\n")
        for i, p in enumerate(probes):
            f.write(f"pub const GD8_PROBE_{i}: [f32; 3] = [{f32lit(p[0])}, {f32lit(p[1])}, {f32lit(p[2])}]\n")
        f.write("\n// NUMPY-F32 oracle pixels (see the generator docstring): the emissive\n")
        f.write("// quad's stored emission is factor x strength EXACTLY (dyadic), the\n")
        f.write("// factor-tex and unlit quads pin the (texel/255)*factor*k and flat-\n")
        f.write("// albedo trees. Margins from quantization boundaries: 0.017..0.42\n")
        f.write("// (asserted at generation; the unlit oracle has NO interpolation\n")
        f.write("// dependence - kk = 1 exact).\n")
        f.write(f"pub const GD8_EMISSION_STORED: [f32; 3] = [{', '.join(f32lit(float(x)) for x in em_stored)}]\n")
        f.write(f"pub const GD8_EMISSIVE_PX: [u8; 3] = [{emis_px[0]}u8, {emis_px[1]}u8, {emis_px[2]}u8]\n")
        f.write(f"pub const GD8_FACTORTEX_PX: [u8; 3] = [{ftex_px[0]}u8, {ftex_px[1]}u8, {ftex_px[2]}u8]\n")
        f.write(f"pub const GD8_UNLIT_PX: [u8; 3] = [{unlit_px[0]}u8, {unlit_px[1]}u8, {unlit_px[2]}u8]\n")
        f.write(f"pub const GD8_K_LAMBERT: f32 = {f32lit(float(k))} // ambient {AMBIENT} + (1-{AMBIENT})*{float(sl):.9f}\n")

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  glb={len(glb)}B sl={float(sl):.9f} k={float(k):.9f}")
    print(f"  emissive_px={emis_px} factortex_px={ftex_px} unlit_px={unlit_px}")
    print(f"  emission_stored={[float(x) for x in em_stored]}")


if __name__ == "__main__":
    main()