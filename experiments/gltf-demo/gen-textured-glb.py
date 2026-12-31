#!/usr/bin/env python3
"""Demo asset generator for the glTF texture-pipeline witness (Arc A
deepening). Emits experiments/gltf-demo/glb_tex_data.blood: a textured-quad
GLB scene (Pillow-encoded 256x256 quadrant PNG embedded as a bufferView
image) plus the demo's INDEPENDENT witness constants (probe world positions,
expected texel colors, shape counts).

The quad sits in the XY plane at z=0 facing +Z, centered (0, 0.8, 0) with
half-extent 1.2 - the demo's existing camera/light/view witnesses reuse
directly. UVs span [0,1]^2 with glTF's top-left-origin v-down convention, so
texture quadrant TL/TR/BL/BR land on screen TL/TR/BL/BR (no flip anywhere).

Regenerate (repo root):  python3 experiments/gltf-demo/gen-textured-glb.py
"""
import io
import json
import os
import struct

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "glb_tex_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

TEX_W = 256
TEX_H = 256
# Quadrant colors (the demo's atlas vocabulary + blue/yellow extensions).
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

    # Geometry: quad in XY facing +Z, CCW from outside (the engine's winding
    # convention - the GPU lane culls back faces with FrontFace_CCW, so the
    # index order MUST be counter-clockwise seen from +Z); glTF v-down UVs.
    #   v0 TL (CX-HALF, CY+HALF, 0) uv (0,0)
    #   v1 TR (CX+HALF, CY+HALF, 0) uv (1,0)
    #   v2 BR (CX+HALF, CY-HALF, 0) uv (1,1)
    #   v3 BL (CX-HALF, CY-HALF, 0) uv (0,1)
    pos = [CX - HALF, CY + HALF, 0.0,
           CX + HALF, CY + HALF, 0.0,
           CX + HALF, CY - HALF, 0.0,
           CX - HALF, CY - HALF, 0.0]
    nrm = [0.0, 0.0, 1.0] * 4
    uv = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0]
    idx = [0, 3, 2, 0, 2, 1]  # (TL,BL,BR) + (TL,BR,TR): CCW seen from +Z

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
        "asset": {"version": "2.0", "generator": "niubee-gltf-demo-gen-textured"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "TexQuadNode", "mesh": 0}],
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
        "materials": [{"name": "TexQuadMat",
                       "pbrMetallicRoughness": {
                           "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                           "metallicFactor": 0.0,
                           "roughnessFactor": 0.9,
                           "baseColorTexture": {"index": 0}}}],
        "samplers": [{"wrapS": 10497, "wrapT": 10497, "minFilter": 9728, "magFilter": 9985}],
        "textures": [{"source": 0, "sampler": 0}],
        "images": [{"bufferView": 4, "mimeType": "image/png"}],
    }
    glb = glb_pack(jobj, bin_data)

    # Quadrant-center world positions (UV 0.25/0.75 mixed across the quad).
    q = HALF * 0.5
    probes = {
        "TL": (CX - q, CY + q, 0.0),
        "TR": (CX + q, CY + q, 0.0),
        "BL": (CX - q, CY - q, 0.0),
        "BR": (CX + q, CY - q, 0.0),
    }

    with open(OUT, "w") as f:
        f.write("// --------------------------------------------------------------------\n")
        f.write("// GENERATED FILE - DO NOT EDIT BY HAND.\n")
        f.write("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-textured-glb.py\n")
        f.write("//\n")
        f.write("// Textured-quad witness scene for experiments/gltf-demo (Arc A texture\n")
        f.write("// pipeline): GLB bytes + the demo's INDEPENDENT expectations (probe\n")
        f.write("// world positions, analytic texel colors, shape counts).\n")
        f.write("// --------------------------------------------------------------------\n")
        f.write("\nnamespace gltf.demo\n\n")
        f.write(f"pub const GD2_SCENE_GLB: [u8; {len(glb)}] = [\n")
        line = []
        for b in glb:
            line.append(f"0x{b:02X}")
            if len(line) == 20:
                f.write("    " + ", ".join(line) + ",\n")
                line = []
        if line:
            f.write("    " + ", ".join(line) + ",\n")
        f.write("]\n\n")
        f.write(f"pub const GD2_TEX_W: u64 = {TEX_W}u64\n")
        f.write(f"pub const GD2_TEX_H: u64 = {TEX_H}u64\n")
        f.write("pub const GD2_NODE_N: u64 = 1u64\n")
        f.write("pub const GD2_MESHREC_N: u64 = 1u64\n")
        f.write("pub const GD2_MAT_N: u64 = 1u64\n")
        f.write("pub const GD2_TEX_N: u64 = 1u64\n\n")
        for name, (x, y, z) in probes.items():
            f.write(f"pub const GD2_PROBE_{name}: [f32; 3] = [{f32lit(x)}, {f32lit(y)}, {f32lit(z)}]\n")
        f.write("\n")
        for name, col in (("TL", COL_TL), ("TR", COL_TR), ("BL", COL_BL), ("BR", COL_BR)):
            f.write(f"pub const GD2_COL_{name}: [u8; 4] = [{col[0]}u8, {col[1]}u8, {col[2]}u8, 255u8]\n")
        # Texel probe offsets (byte index into the decoded RGBA stream):
        # quadrant interiors, 64px in from each corner region center.
        tx = TEX_W // 4
        ty = TEX_H // 4
        offs = {
            "TL": (ty * TEX_W + tx) * 4,
            "TR": (ty * TEX_W + (TEX_W - 1 - tx)) * 4,
            "BL": ((TEX_H - 1 - ty) * TEX_W + tx) * 4,
            "BR": ((TEX_H - 1 - ty) * TEX_W + (TEX_W - 1 - tx)) * 4,
        }
        for name, off in offs.items():
            f.write(f"pub const GD2_TEXEL_{name}_AT: u64 = {off}u64\n")

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  glb={len(glb)}B png={len(png)}B")


if __name__ == "__main__":
    main()