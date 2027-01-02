#!/usr/bin/env python3
"""Editor x import fixture generator (slices E+C of the R241 arc, the
BINDING + MATERIAL-FACTOR witnesses; scenario CW of
scripts/scene-editor-check.sh).

Emits a two-node GLB scene that witnesses the editor import leg's RECORD
BINDING and MATERIAL-FACTOR PROP CARRY end to end:

  - Mesh "TwoPrimMesh": TWO primitives (two cubes, duplicated accessors),
    prim0 -> MatRed (solid-red 32x32 texture), prim1 -> MatBlue (solid-blue
    32x32 texture). The importer yields TWO records for node NodeA (one per
    primitive), so the record table is [rec0(A,red), rec1(A,blue),
    rec2(B,green)] while the SOURCE mesh indices are [0, 1].
  - Mesh "OnePrimMesh": ONE primitive (cube) -> MatGreen (solid-green
    32x32 texture), owned by NodeB.
  - NodeA -> TwoPrimMesh at (-1.6, -0.8, 0); NodeB -> OnePrimMesh at
    (1.6, -0.8, 0) (the CV-proven disjoint silhouette layout).

THE BINDING WITNESS (slice E): the naive source-mesh-index binding maps
NodeB onto record 1 (node A's BLUE primitive) - the latent misbind R241
found. The owning-node binding (GltfMeshRec.node) maps NodeB onto record 2
(its OWN green primitive). Pixel probe: red>0 AND green>0 AND blue==0 under
the fix; the mutation (naive binding) flips it to blue>0 AND green==0 - the
strict zero-channel color classes make the inversion unambiguous.

THE FACTOR WITNESS (slice C): every material carries DISTINCT factor values
(all exact binary fractions, JSON-round-trippable):
  MatRed:   albedo (1,0,0,1)  metallic 0.125  roughness 0.875  emissive (0.25,0,0)
  MatBlue:  albedo (0,0,1,1)  metallic 0.375  roughness 0.625  emissive (0,0.25,0)
  MatGreen: albedo (0,1,0,1)  metallic 0.25   roughness 0.75   emissive (0,0,0.25)
The saved doc's props must carry node-attributed mat_* entries (NodeA <-
MatRed, NodeB <- MatGreen - the first-record material counterpart), and the
undo must drop them with the doc snapshot.

Cube geometry/UVs follow gen-tex-fixture.py (CCW-from-outside winding,
outward normals, full [0,1]^2 uv maps). PNG encoding is DEPENDENCY-FREE
(zlib + struct, color type 6 RGBA, filter 0 scanlines, zlib level 9); 32x32
sources hit the atlas pack's texel-exact direct-copy path. GLB layout
follows the curated-payload discipline: EVERY bufferView carries its
"buffer" field (the R240 fixture lesson).

Regenerate (repo root):  python3 experiments/scene-editor/gen-bind-fixture.py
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
DEFAULT_OUT = os.path.join(HERE, "assets", "bind_witness.glb")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

H = 0.6  # cube half-extent (the CV-proven size)

# Node translations (the CV-proven disjoint layout: silhouettes never straddle).
NODES = [
    ("NodeA", (-1.6, -0.8, 0.0)),
    ("NodeB", (1.6, -0.8, 0.0)),
]


def f32(x):
    """Exact f32 round-trip (the repo's literal convention)."""
    return struct.unpack("<f", struct.pack("<f", x))[0]


def cube_geometry():
    """24 verts / 36 indices, CCW-from-outside winding, outward normals.

    Returns (positions, normals, uvs, indices) as flat lists (24 entries each
    for pos/nrm/uv). Identical to gen-tex-fixture.py's cube (the solid-color
    textures make the uv map inconsequential, but the full [0,1]^2 maps keep
    the fixture consistent with the textured-path contract).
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
        # The offset must shift PAST the alignment padding (a latent bug in
        # gen-tex-fixture.py's copy: it records the pre-padding offset, which
        # mispoints any view that follows an unaligned one - harmless there
        # only because its unaligned view is the LAST view; this fixture's
        # green PNG follows the unaligned blue PNG, so the shift is required).
        off = off + pad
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

    # Per-cube vertex/index accessors - DUPLICATED per primitive (three
    # identical cubes: A-prim0 red, A-prim1 blue, B green). Duplication keeps
    # every primitive self-contained (no accessor-sharing assumptions on the
    # importer side) at a trivial byte cost.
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

    # Textures: 32x32 solid red / blue / green (texel-exact direct-copy path).
    png_red = png_rgba(32, 32, lambda x, y: (255, 0, 0, 255))
    png_blue = png_rgba(32, 32, lambda x, y: (0, 0, 255, 255))
    png_green = png_rgba(32, 32, lambda x, y: (0, 255, 0, 255))
    vi_red = add_view(png_red)
    vi_blue = add_view(png_blue)
    vi_green = add_view(png_green)

    jobj = {
        "asset": {"version": "2.0", "generator": "gen-bind-fixture.py"},
        "scene": 0,
        "scenes": [{"name": "bindwitness", "nodes": [0, 1]}],
        "nodes": [
            {"name": name, "mesh": i, "translation": [f32(t[0]), f32(t[1]), f32(t[2])]}
            for i, (name, t) in enumerate(NODES)
        ],
        "meshes": [
            {"name": "TwoPrimMesh", "primitives": [
                {"attributes": {"POSITION": cube_acc[0][0], "NORMAL": cube_acc[0][1],
                                "TEXCOORD_0": cube_acc[0][2]},
                 "indices": cube_acc[0][3], "material": 0, "mode": 4},
                {"attributes": {"POSITION": cube_acc[1][0], "NORMAL": cube_acc[1][1],
                                "TEXCOORD_0": cube_acc[1][2]},
                 "indices": cube_acc[1][3], "material": 1, "mode": 4},
            ]},
            {"name": "OnePrimMesh", "primitives": [
                {"attributes": {"POSITION": cube_acc[2][0], "NORMAL": cube_acc[2][1],
                                "TEXCOORD_0": cube_acc[2][2]},
                 "indices": cube_acc[2][3], "material": 2, "mode": 4},
            ]},
        ],
        "materials": [
            {"name": "MatRed",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [1.0, 0.0, 0.0, 1.0],
                 "baseColorTexture": {"index": 0},
                 "metallicFactor": 0.125, "roughnessFactor": 0.875},
             "emissiveFactor": [0.25, 0.0, 0.0]},
            {"name": "MatBlue",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.0, 0.0, 1.0, 1.0],
                 "baseColorTexture": {"index": 1},
                 "metallicFactor": 0.375, "roughnessFactor": 0.625},
             "emissiveFactor": [0.0, 0.25, 0.0]},
            {"name": "MatGreen",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [0.0, 1.0, 0.0, 1.0],
                 "baseColorTexture": {"index": 2},
                 "metallicFactor": 0.25, "roughnessFactor": 0.75},
             "emissiveFactor": [0.0, 0.0, 0.25]},
        ],
        "samplers": [{"magFilter": 9728, "minFilter": 9728}],
        "textures": [{"sampler": 0, "source": 0},
                     {"sampler": 0, "source": 1},
                     {"sampler": 0, "source": 2}],
        "images": [
            {"mimeType": "image/png", "bufferView": vi_red},
            {"mimeType": "image/png", "bufferView": vi_blue},
            {"mimeType": "image/png", "bufferView": vi_green},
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