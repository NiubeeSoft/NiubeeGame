#!/usr/bin/env python3
"""Demo asset generator for the curated-KHR-extension witness (Arc A
deepening part 4). Emits experiments/gltf-demo/glb_khr_data.blood: a
textured-quad GLB scene carrying THREE curated KHR extensions in one
document plus the demo's INDEPENDENT witness constants.

Scene layout (mirrors gen-textured-glb.py's GD2 quad exactly - same geometry,
same camera/light/atlas witnesses reuse directly):
  mat0: baseColorTexture WITH KHR_texture_transform {offset: [0.5, 0.0]}.
        Rotation is deliberately ABSENT (spec default 0): the bake is then
        pure f32 arithmetic (no std.f32 trig in the rendered path), which
        keeps the cross-leg byte-identity contract construction-safe. The
        offset shifts texture content half a tile right: the screen-TL
        quadrant now samples the texture's TR quadrant (green instead of
        red) and screen-BL samples BR (yellow instead of blue).
  mat1: emissiveFactor [0.2,0.4,0.6] + KHR_materials_emissive_strength
        {emissiveStrength: 3.5} -> emission (0.7,1.4,2.1)-class oracle.
  mat2: KHR_materials_unlit {} -> stored flag + GLTF_R_UNLIT_STORED report.
        Materials 1/2 carry NO mesh (the importer parses the material table
        wholesale; reachability is not demanded - documented).
  Top-level extensionsUsed declares all three (realistic exporter behavior;
  decorative EXT_DECLARED reports fire alongside).

Witness constants: shape counts, the baked TL/TR corner UVs (hand-computable:
u' = u + 0.5), emissive oracle triples (f32-packed via the generator), probe
world positions for the pixel witness.

Regenerate (repo root):  python3 experiments/gltf-demo/gen-khr-glb.py
"""
import io
import json
import os
import struct

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "glb_khr_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

TEX_W = 256
TEX_H = 256
# Quadrant colors: IDENTICAL vocabulary to gen-textured-glb.py (the control
# scene's atlas) so the shifted-content probes compare like with like.
COL_TL = (200, 40, 40)     # red
COL_TR = (40, 160, 60)     # green
COL_BL = (40, 80, 200)     # blue
COL_BR = (200, 180, 40)    # yellow

CX, CY, HALF = 0.0, 0.8, 1.2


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
    im = Image.new("RGBA", (TEX_W, TEX_H))
    px = im.load()
    half = TEX_W // 2
    for y in range(TEX_H):
        for x in range(TEX_W):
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


def main():
    png = quadrant_png()

    # Geometry: IDENTICAL to the GD2 textured quad (XY plane facing +Z, CCW
    # from outside, glTF v-down UVs spanning [0,1]^2).
    pos = [CX - HALF, CY + HALF, 0.0,
           CX + HALF, CY + HALF, 0.0,
           CX + HALF, CY - HALF, 0.0,
           CX - HALF, CY - HALF, 0.0]
    nrm = [0.0, 0.0, 1.0] * 4
    uv = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0]
    idx = [0, 3, 2, 0, 2, 1]

    bin_data = b""
    def align4():
        nonlocal bin_data
        bin_data += b"\x00" * ((-len(bin_data)) % 4)
    align4()
    bv_pos = len(bin_data); bin_data += struct.pack("<%df" % len(pos), *pos)
    align4()
    bv_nrm = len(bin_data); bin_data += struct.pack("<%df" % len(nrm), *nrm)
    align4()
    bv_uv = len(bin_data); bin_data += struct.pack("<%df" % len(uv), *uv)
    align4()
    bv_idx = len(bin_data); bin_data += struct.pack("<%dH" % len(idx), *idx)
    align4()
    bv_png = len(bin_data); bin_data += png

    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gltf-demo-gen-khr"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "KhrQuadNode", "mesh": 0}],
        "meshes": [{"primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
            "material": 0}]}],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": 4, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5123, "count": 6, "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": bv_pos, "byteLength": len(pos) * 4},
            {"buffer": 0, "byteOffset": bv_nrm, "byteLength": len(nrm) * 4},
            {"buffer": 0, "byteOffset": bv_uv, "byteLength": len(uv) * 4},
            {"buffer": 0, "byteOffset": bv_idx, "byteLength": len(idx) * 2},
            {"buffer": 0, "byteOffset": bv_png, "byteLength": len(png)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [
            {"name": "KhrTexQuadMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9,
                 "baseColorTexture": {
                     "index": 0,
                     "extensions": {
                         "KHR_texture_transform": {"offset": [0.5, 0.0]}}}}},
            {"name": "KhrEmissiveMat",
             "emissiveFactor": [0.2, 0.4, 0.6],
             "extensions": {
                 "KHR_materials_emissive_strength": {"emissiveStrength": 3.5}}},
            {"name": "KhrUnlitMat",
             "extensions": {"KHR_materials_unlit": {}}},
        ],
        "samplers": [{"wrapS": 10497, "wrapT": 10497, "minFilter": 9728, "magFilter": 9985}],
        "textures": [{"source": 0, "sampler": 0}],
        "images": [{"bufferView": 4, "mimeType": "image/png"}],
        "extensionsUsed": ["KHR_texture_transform",
                           "KHR_materials_emissive_strength",
                           "KHR_materials_unlit"],
    }
    glb = glb_pack(jobj, bin_data)

    # Emissive oracle: factor x strength, ONE f64 rounding packed to f32
    # (mirrors the importer's parse-time pipeline exactly).
    em = [struct.unpack("f", struct.pack("f", 0.2 * 3.5))[0],
          struct.unpack("f", struct.pack("f", 0.4 * 3.5))[0],
          struct.unpack("f", struct.pack("f", 0.6 * 3.5))[0]]

    # Baked corner UVs (hand-computable, rotation 0): u' = u + 0.5.
    # TL corner world (CX-HALF, CY+HALF, 0) carries authored uv (0,0) ->
    # baked (0.5, 0); TR corner (CX+HALF, CY+HALF, 0) uv (1,0) -> (1.5, 0).
    tl_uv = (0.5, 0.0)
    tr_uv = (1.5, 0.0)

    # Pixel-witness probes: quadrant centers (UV 0.25/0.75 mixed across the
    # quad). With offset [0.5, 0] the screen-TL center samples texture
    # (0.75, 0.25) -> TR quadrant GREEN; screen-BL center samples
    # (0.75, 0.75) -> BR quadrant YELLOW. (Control GD2 renders RED/BLUE at
    # the same probes - the T3 witness pins that.)
    q = HALF * 0.5
    probe_tl = (CX - q, CY + q, 0.0)
    probe_bl = (CX - q, CY - q, 0.0)

    with open(OUT, "w") as f:
        f.write("// --------------------------------------------------------------------\n")
        f.write("// GENERATED FILE - DO NOT EDIT BY HAND.\n")
        f.write("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-khr-glb.py\n")
        f.write("//\n")
        f.write("// Curated-KHR witness scene for experiments/gltf-demo (Arc A deepening\n")
        f.write("// part 4): GLB bytes + the demo's INDEPENDENT expectations (shape\n")
        f.write("// counts, baked corner UVs, emissive oracle, probe positions).\n")
        f.write("// --------------------------------------------------------------------\n")
        f.write("\nnamespace gltf.demo\n\n")
        f.write(f"pub const GD5_SCENE_GLB: [u8; {len(glb)}] = [\n")
        line = []
        for b in glb:
            line.append(f"0x{b:02X}")
            if len(line) == 20:
                f.write("    " + ", ".join(line) + ",\n")
                line = []
        if line:
            f.write("    " + ", ".join(line) + ",\n")
        f.write("]\n\n")
        f.write(f"pub const GD5_NODE_N: u64 = 1u64\n")
        f.write(f"pub const GD5_MESHREC_N: u64 = 1u64\n")
        f.write(f"pub const GD5_MAT_N: u64 = 3u64\n")
        f.write(f"pub const GD5_TEX_N: u64 = 1u64\n\n")
        f.write(f"pub const GD5_TL_CORNER: [f32; 3] = [{f32lit(CX - HALF)}, {f32lit(CY + HALF)}, {f32lit(0.0)}]\n")
        f.write(f"pub const GD5_TR_CORNER: [f32; 3] = [{f32lit(CX + HALF)}, {f32lit(CY + HALF)}, {f32lit(0.0)}]\n")
        f.write(f"pub const GD5_TL_UV: [f32; 2] = [{f32lit(tl_uv[0])}, {f32lit(tl_uv[1])}]\n")
        f.write(f"pub const GD5_TR_UV: [f32; 2] = [{f32lit(tr_uv[0])}, {f32lit(tr_uv[1])}]\n")
        f.write(f"pub const GD5_EMISSION: [f32; 3] = [{f32lit(em[0])}, {f32lit(em[1])}, {f32lit(em[2])}]\n")
        f.write(f"pub const GD5_PROBE_TL: [f32; 3] = [{f32lit(probe_tl[0])}, {f32lit(probe_tl[1])}, {f32lit(probe_tl[2])}]\n")
        f.write(f"pub const GD5_PROBE_BL: [f32; 3] = [{f32lit(probe_bl[0])}, {f32lit(probe_bl[1])}, {f32lit(probe_bl[2])}]\n")

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  glb={len(glb)}B png={len(png)}B emission={[repr(x) for x in em]}")


if __name__ == "__main__":
    main()