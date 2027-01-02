#!/usr/bin/env python3
"""Editor x import fixture generator (R241, the textured-preview slice).

Emits a three-node GLB scene that witnesses the editor preview's TEXTURED
path end to end (scenario CV of scripts/scene-editor-check.sh):

  - RedBox:  cube, material -> 32x32 SOLID RED (255,0,0) PNG texture.
             32x32 == one atlas cell, so the pack is texel-exact (the
             direct-copy resample path).
  - BlueBox: cube, material -> 64x64 HALF-BLUE/HALF-GREEN PNG texture
             (left half (0,0,255), right half (0,255,0)). The 64->32
             nearest resample keeps the exact 16+16 column split, and the
             two-tone split makes the UV remap END-TO-END visible: a broken
             remap collapses sampling onto one clamped cell column and
             loses the blue half entirely (the mutation-teeth target).
  - GrayBox: cube, FACTOR-ONLY material (baseColorFactor grey, NO texture)
             - the mixed-scene witness that untextured nodes still ride the
             flat kernel inside a textured session.

Cube UVs map each face's u axis so the FRONT (+Z, camera-facing) face gets
u=0 at world -x (screen left) and v=0 at the top (the glTF v-down image
convention), so the blue/green halves land screen-left/screen-right on the
front face. Every face carries a full [0,1]^2 uv map.

PNG encoding is DEPENDENCY-FREE (zlib + struct, color type 6 RGBA, filter 0
scanlines, zlib level 9). GLB layout follows the curated-payload discipline:
EVERY bufferView carries its "buffer" field (the R240 fixture lesson - the
importer requires it under its curated-payload rule).

Regenerate (repo root):  python3 experiments/scene-editor/gen-tex-fixture.py
                           [OUT_PATH]
Deterministic: fixed colors/geometry, no timestamps, fixed compression -
byte-identical output across runs on one interpreter (the check script pins
regeneration determinism by generating twice and cmping).
"""
import json
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.join(HERE, "assets", "tex_preview.glb")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

H = 0.6  # cube half-extent

# Node translations (spread inside the preview camera's frustum, silhouettes
# disjoint so the pixel probes never straddle two meshes).
NODES = [
    ("RedBox", (-1.6, -0.8, 0.0)),
    ("BlueBox", (1.6, -0.8, 0.0)),
    ("GrayBox", (0.0, 1.6, 0.0)),
]


def f32(x):
    """Exact f32 round-trip (the repo's literal convention)."""
    return struct.unpack("<f", struct.pack("<f", x))[0]


def cube_geometry():
    """24 verts / 36 indices, CCW-from-outside winding, outward normals.

    Returns (positions, normals, uvs) as flat lists of 24 entries. UV maps:
    side faces carry (0,1),(1,1),(1,0),(0,0) over their four corners (v=0 at
    the TOP corner, u along the face's horizontal axis); top/bottom carry
    (0,0),(1,0),(1,1),(0,1). The front (+Z) face gets u=0 at world -x so the
    texture's left half lands screen-left.
    """
    h = H
    faces = [
        # (normal, v0, v1, v2, v3, uv0, uv1, uv2, uv3)
        ((0, 0, 1), (-h, -h, h), (h, -h, h), (h, h, h), (-h, h, h),
         (0, 1), (1, 1), (1, 0), (0, 0)),
        ((0, 0, -1), (h, -h, -h), (-h, -h, -h), (-h, h, -h), (h, h, -h),
         (0, 1), (1, 1), (1, 0), (0, 0)),
        ((1, 0, 0), (h, -h, h), (h, -h, -h), (h, h, -h), (h, h, h),
         (0, 1), (1, 1), (1, 0), (0, 0)),
        ((-1, 0, 0), (-h, -h, -h), (-h, -h, h), (-h, h, h), (-h, h, -h),
         (0, 1), (1, 1), (1, 0), (0, 0)),
        ((0, 1, 0), (-h, h, h), (h, h, h), (h, h, -h), (-h, h, -h),
         (0, 0), (1, 0), (1, 1), (0, 1)),
        ((0, -1, 0), (-h, -h, -h), (h, -h, -h), (h, -h, h), (-h, -h, h),
         (0, 0), (1, 0), (1, 1), (0, 1)),
    ]
    pos, nrm, uv = [], [], []
    for n, v0, v1, v2, v3, t0, t1, t2, t3 in faces:
        for v in (v0, v1, v2, v3):
            pos.append(v)
            nrm.append(n)
        for t in (t0, t1, t2, t3):
            uv.append(t)
    idx = []
    for f in range(6):
        b = f * 4
        idx += [b, b + 1, b + 2, b, b + 2, b + 3]
    return pos, nrm, uv, idx


def png_rgba(w, h, pixel_fn):
    """Dependency-free PNG (color type 6, 8-bit, filter 0, zlib level 9)."""
    def chunk(typ, data):
        return (struct.pack(">I", len(data)) + typ + data
                + struct.pack(">I", zlib.crc32(typ + data) & 0xFFFFFFFF))

    raw = bytearray()
    for y in range(h):
        raw.append(0)  # filter type 0 per scanline
        for x in range(w):
            r, g, b, a = pixel_fn(x, y)
            raw += bytes((r, g, b, a))
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
            + chunk(b"IEND", b""))


def build_glb():
    pos, nrm, uv, idx = cube_geometry()
    bin_parts = []
    views = []   # (bufferView dict fields) appended in order
    accs = []

    def add_view(data, target=None):
        off = sum(len(p) for p in bin_parts)
        pad = (-off) % 4
        if pad:
            bin_parts.append(b"\x00" * pad)
        bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target is not None:
            bv["target"] = target
        bin_parts.append(data)
        views.append(bv)
        return len(views) - 1

    def add_acc(view_i, ct, type_, count, extra=None):
        a = {"bufferView": view_i, "componentType": ct, "count": count,
             "type": type_}
        if extra:
            a.update(extra)
        accs.append(a)
        return len(accs) - 1

    # Per-cube vertex/index accessors (three identical cubes).
    cube_acc = []
    for _ in range(3):
        pos_b = b"".join(struct.pack("<3f", *[f32(c) for c in v]) for v in pos)
        nrm_b = b"".join(struct.pack("<3f", *[f32(c) for c in v]) for v in nrm)
        uv_b = b"".join(struct.pack("<2f", *[f32(c) for c in v]) for v in uv)
        idx_b = struct.pack("<36H", *idx)
        vi_pos = add_view(pos_b, 34962)
        vi_nrm = add_view(nrm_b, 34962)
        vi_uv = add_view(uv_b, 34962)
        vi_idx = add_view(idx_b, 34963)
        mn = [min(v[k] for v in pos) for k in range(3)]
        mx = [max(v[k] for v in pos) for k in range(3)]
        a_pos = add_acc(vi_pos, 5126, "VEC3", 24,
                        {"min": [f32(c) for c in mn], "max": [f32(c) for c in mx]})
        a_nrm = add_acc(vi_nrm, 5126, "VEC3", 24)
        a_uv = add_acc(vi_uv, 5126, "VEC2", 24)
        a_idx = add_acc(vi_idx, 5123, "SCALAR", 36)
        cube_acc.append((a_pos, a_nrm, a_uv, a_idx))

    # Textures: 32x32 solid red; 64x64 left-blue/right-green.
    png_red = png_rgba(32, 32, lambda x, y: (255, 0, 0, 255))
    png_blue = png_rgba(64, 64, lambda x, y: (0, 0, 255, 255) if x < 32 else (0, 255, 0, 255))
    vi_red = add_view(png_red)
    vi_blue = add_view(png_blue)

    jobj = {
        "asset": {"version": "2.0", "generator": "gen-tex-fixture.py"},
        "scene": 0,
        "scenes": [{"name": "texpreview", "nodes": [0, 1, 2]}],
        "nodes": [
            {"name": name, "mesh": i, "translation": [f32(t[0]), f32(t[1]), f32(t[2])]}
            for i, (name, t) in enumerate(NODES)
        ],
        "meshes": [
            {"name": f"{name}Mesh",
             "primitives": [{
                 "attributes": {"POSITION": ca[0], "NORMAL": ca[1], "TEXCOORD_0": ca[2]},
                 "indices": ca[3],
                 "material": i,
                 "mode": 4,
             }]}
            for i, (name, _) in enumerate(NODES) for ca in [cube_acc[i]]
        ],
        "materials": [
            {"name": "RedMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                 "baseColorTexture": {"index": 0},
                 "metallicFactor": 1.0, "roughnessFactor": 1.0}},
            {"name": "BlueMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                 "baseColorTexture": {"index": 1},
                 "metallicFactor": 1.0, "roughnessFactor": 1.0}},
            {"name": "GrayMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.5, 0.5, 0.5, 1.0],
                 "metallicFactor": 1.0, "roughnessFactor": 1.0}},
        ],
        "samplers": [{"magFilter": 9728, "minFilter": 9728}],
        "textures": [{"sampler": 0, "source": 0}, {"sampler": 0, "source": 1}],
        "images": [
            {"mimeType": "image/png", "bufferView": vi_red},
            {"mimeType": "image/png", "bufferView": vi_blue},
        ],
        "accessors": accs,
        "bufferViews": views,
        "buffers": [{"byteLength": 0}],  # patched below
    }

    bin_data = b"".join(bin_parts)
    jobj["buffers"][0]["byteLength"] = len(bin_data)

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


def main():
    out_path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_OUT
    glb = build_glb()
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(glb)
    print(f"wrote {out_path} ({len(glb)} bytes)")


if __name__ == "__main__":
    main()