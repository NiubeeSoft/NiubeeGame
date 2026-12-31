#!/usr/bin/env python3
"""Reference-asset generator for the glTF 2.0 import pipeline (Arc A).

Stdlib-only (struct/json/base64/os/sys) so regeneration is trivial on any
python3. Generates three artifact families:

  1. experiments/gltf-demo/assets/*.glb   - small KNOWN-geometry reference
     assets (unit cube, pyramid, quad strip, multi-node hierarchy, material
     factors, oversized grid, normalized-int normals, 90-degree rotation,
     demo scene). Committed and human-inspectable; any glTF viewer can open
     them.
  2. runtime/gltf_test_data.blood         - GENERATED oracle constants for
     runtime/gltf_import_tests.blood: every asset's raw bytes plus its
     independently-computed expected import result (vertex positions/normals/
     uvs/indices, node hierarchy + world matrices, material factors, chunk
     layout for the oversized primitive, rejection codes), plus the INTEROP
     WITNESS pair (spec-conformant external-style GLBs: explicit mode 4 and
     absent-mode variants of the cube geometry). Expectations are
     hand-derived geometry tables in this file (or a separate Python chunking
     oracle), NEVER output of the Blood importer - element-wise exact f32
     comparisons in the tests are only meaningful against an independent
     source. Non-dyadic values (e.g. pyramid side normals) are packed as f32
     here and emitted as exact-round-trip decimal literals: the importer must
     byte-copy what the generator authored.

Primitive-mode enum (glTF 2.0 spec): 0=POINTS, 1=LINES, 2=LINE_LOOP,
3=LINE_STRIP, 4=TRIANGLES, 5=TRIANGLE_STRIP, 6=TRIANGLE_FAN; an ABSENT mode
defaults to 4. Every primitive this generator emits states mode 4 explicitly
(the pre-flip assets said 0, matching the importer's then-inverted check; the
flip moved both sides together - see the test file header for the rationale).
  3. experiments/gltf-demo/glb_data.blood - the demo scene's GLB bytes as a
     const array (the demo embeds its asset so it stays pure/wasip1-capable).

Regenerate (repo root):
    python3 scripts/gen-test-glb.py

Coordinate conventions (pinned here, verified by the Blood tests):
  glTF 2.0 is right-handed, +Y up, CCW front faces, column-major node.matrix.
  The engine (runtime/math3d.blood header, runtime/mesh3d.blood header) uses
  the SAME conventions, so the importer applies NO axis flip / winding swap;
  the tests pin this with exact world-matrix assertions and the demo pins it
  with pixel witnesses.
"""

import base64
import json
import math
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ASSET_DIR = os.path.join(ROOT, "experiments", "gltf-demo", "assets")
TEST_DATA = os.path.join(ROOT, "runtime", "gltf_test_data.blood")
DEMO_DATA = os.path.join(ROOT, "experiments", "gltf-demo", "glb_data.blood")

# --------------------------------------------------------------------------
# f32 helpers. Every expected float is packed through struct so the literal
# emitted into Blood round-trips to the EXACT f32 bits (repr of the f64 that
# holds the f32 value parses back identically under f64->f32 rounding).
# --------------------------------------------------------------------------

def f32_of(x):
    """The exact f32 value of x, as a Python float (f64 holding an f32)."""
    return struct.unpack("<f", struct.pack("<f", x))[0]


def lit_f32(x):
    """Blood f32 literal string that round-trips to the exact f32 bits."""
    return repr(f32_of(x)) + "f32"


def norm3(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    assert l > 0.0
    return (v[0] / l, v[1] / l, v[2] / l)


# --------------------------------------------------------------------------
# GLB container assembly (glTF 2.0 binary format).
# --------------------------------------------------------------------------

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A  # 'JSON'
CHUNK_BIN = 0x004E4942   # 'BIN\0'


def glb_pack(jobj, bin_data):
    js = json.dumps(jobj, separators=(",", ":")).encode("utf-8")
    while len(js) % 4 != 0:
        js += b" "  # JSON chunk pads with spaces (spec)
    if bin_data is not None and len(bin_data) > 0:
        pad = (-len(bin_data)) % 4
        bin_chunk = bin_data + b"\x00" * pad
    else:
        bin_chunk = b""
    total = 12 + 8 + len(js) + (8 + len(bin_chunk) if bin_data else 0)
    out = bytearray()
    out += MAGIC
    out += struct.pack("<I", 2)
    out += struct.pack("<I", total)
    out += struct.pack("<I", len(js))
    out += struct.pack("<I", CHUNK_JSON)
    out += js
    if bin_data:
        out += struct.pack("<I", len(bin_chunk))
        out += struct.pack("<I", CHUNK_BIN)
        out += bin_chunk
    return bytes(out)


def glb_pack_raw(json_text, bin_data):
    """Pack with PRE-SERIALIZED json text (length surgery cases)."""
    js = json_text.encode("utf-8")
    while len(js) % 4 != 0:
        js += b" "
    if bin_data and len(bin_data) > 0:
        pad = (-len(bin_data)) % 4
        bin_chunk = bin_data + b"\x00" * pad
    else:
        bin_chunk = b""
    total = 12 + 8 + len(js) + (8 + len(bin_chunk) if bin_data else 0)
    out = bytearray()
    out += MAGIC
    out += struct.pack("<I", 2)
    out += struct.pack("<I", total)
    out += struct.pack("<I", len(js))
    out += struct.pack("<I", CHUNK_JSON)
    out += js
    if bin_data:
        out += struct.pack("<I", len(bin_chunk))
        out += struct.pack("<I", CHUNK_BIN)
        out += bin_chunk
    return bytes(out)


def glb_unpack(data):
    """Split a GLB back into (jobj, bin) for mutation workflows."""
    assert data[:4] == MAGIC
    version, total = struct.unpack("<II", data[4:12])
    assert version == 2 and total == len(data)
    at = 12
    jlen, jtype = struct.unpack("<II", data[at:at + 8])
    at += 8
    assert jtype == CHUNK_JSON
    jobj = json.loads(data[at:at + jlen].decode("utf-8").strip())
    at += jlen
    bin_data = b""
    if at + 8 <= len(data):
        blen, btype = struct.unpack("<II", data[at:at + 8])
        at += 8
        assert btype == CHUNK_BIN
        bin_data = data[at:at + blen]
    return jobj, bin_data


# --------------------------------------------------------------------------
# Binary payload builders. Each attribute stream is laid out explicitly so
# bufferViews/accessors reference known offsets.
# --------------------------------------------------------------------------

def pack_f32_triple(vs):
    return b"".join(struct.pack("<fff", *v) for v in vs)


def pack_f32_pair(vs):
    return b"".join(struct.pack("<ff", *v) for v in vs)


def pack_u16(vs):
    return b"".join(struct.pack("<H", v) for v in vs)


def pack_u32(vs):
    return b"".join(struct.pack("<I", v) for v in vs)


def pack_u8(vs):
    return b"".join(struct.pack("<B", v) for v in vs)


def pack_i8(vs):
    return b"".join(struct.pack("<b", v) for v in vs)


# --------------------------------------------------------------------------
# Geometry tables (hand-authored; the oracle source of truth).
# --------------------------------------------------------------------------

# Unit cube, half-extent 0.5, 24 verts (4 per face), faces in order
# +X,-X,+Y,-Y,+Z,-Z; each face's four corners CCW seen from OUTSIDE
# (right-handed), UVs (0,0),(1,0),(1,1),(0,1). Matches the engine's
# mesh_cube_tile face pattern at h=0.5 (convention cross-check).
CUBE_FACES = [
    ((1, 0, 0), [(0.5, -0.5, 0.5), (0.5, -0.5, -0.5), (0.5, 0.5, -0.5), (0.5, 0.5, 0.5)]),
    ((-1, 0, 0), [(-0.5, -0.5, -0.5), (-0.5, -0.5, 0.5), (-0.5, 0.5, 0.5), (-0.5, 0.5, -0.5)]),
    ((0, 1, 0), [(-0.5, 0.5, 0.5), (0.5, 0.5, 0.5), (0.5, 0.5, -0.5), (-0.5, 0.5, -0.5)]),
    ((0, -1, 0), [(-0.5, -0.5, -0.5), (0.5, -0.5, -0.5), (0.5, -0.5, 0.5), (-0.5, -0.5, 0.5)]),
    ((0, 0, 1), [(-0.5, -0.5, 0.5), (0.5, -0.5, 0.5), (0.5, 0.5, 0.5), (-0.5, 0.5, 0.5)]),
    ((0, 0, -1), [(0.5, -0.5, -0.5), (-0.5, -0.5, -0.5), (-0.5, 0.5, -0.5), (0.5, 0.5, -0.5)]),
]
CUBE_FACE_UVS = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]


def cube_geometry():
    pos, nrm, uv, idx = [], [], [], []
    for n, corners in CUBE_FACES:
        base = len(pos)
        for k, c in enumerate(corners):
            pos.append(c)
            nrm.append(n)
            uv.append(CUBE_FACE_UVS[k])
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    return pos, nrm, uv, idx


# Pyramid: square base on XZ at y=0 centered origin, half-base 0.5, apex
# (0,1,0). Per-face split (18 verts). Side winding CCW from outside; base
# triangles wind for the outward (0,-1,0) normal. Side normals are the
# mathematically derived normalize(...) values, packed as f32 by the caller.
PYR_APEX = (0.0, 1.0, 0.0)
PYR_BASE = [(-0.5, 0.0, -0.5), (0.5, 0.0, -0.5), (0.5, 0.0, 0.5), (-0.5, 0.0, 0.5)]


def pyramid_geometry():
    pos, nrm, uv, idx = [], [], [], []
    sides = [
        (PYR_BASE[3], PYR_BASE[2], (0.0, 0.5, 1.0)),    # +Z face
        (PYR_BASE[2], PYR_BASE[1], (1.0, -0.5, 0.0)),   # +X face
        (PYR_BASE[1], PYR_BASE[0], (0.0, 0.5, -1.0)),   # -Z face
        (PYR_BASE[0], PYR_BASE[3], (-1.0, 0.5, 0.0)),   # -X face
    ]
    for a, b, nraw in sides:
        n = norm3(nraw)
        base = len(pos)
        pos += [a, b, PYR_APEX]
        nrm += [n, n, n]
        uv += [(0.0, 0.0), (1.0, 0.0), (0.5, 1.0)]
        idx += [base, base + 1, base + 2]
    # Base: two triangles, outward normal (0,-1,0).
    n = (0.0, -1.0, 0.0)
    base = len(pos)
    pos += [PYR_BASE[0], PYR_BASE[2], PYR_BASE[3]]
    nrm += [n, n, n]
    uv += [(0.0, 0.0), (1.0, 1.0), (0.0, 1.0)]
    idx += [base, base + 1, base + 2]
    base = len(pos)
    pos += [PYR_BASE[0], PYR_BASE[1], PYR_BASE[2]]
    nrm += [n, n, n]
    uv += [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0)]
    idx += [base, base + 1, base + 2]
    return pos, nrm, uv, idx


# Quad strip: XY plane at z=0, 4 shared verts, 2 CCW-from-+Z triangles.
QUAD_POS = [(-1.0, -1.0, 0.0), (1.0, -1.0, 0.0), (1.0, 1.0, 0.0), (-1.0, 1.0, 0.0)]
QUAD_NRM = [(0.0, 0.0, 1.0)] * 4
QUAD_UV = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]
QUAD_IDX = [0, 1, 2, 0, 2, 3]

# --------------------------------------------------------------------------
# Chunking oracle: an INDEPENDENT Python implementation of the documented
# Blood-side capacity policy (greedy triangle accumulation; flush the current
# chunk when the next triangle would exceed 256 unique verts or 256 indices;
# boundary vertices duplicated per chunk; local index remap by first
# appearance). Same contract, separate implementation - the tests compare
# Blood output against this.
# --------------------------------------------------------------------------

MESH_MAX_VERTS = 256
MESH_MAX_IDX = 256


def simulate_chunks(tris):
    chunks = []
    cur_vmap = {}
    cur_verts = []
    cur_idx = []

    def flush():
        if cur_verts:
            chunks.append({"verts": list(cur_verts), "idx": list(cur_idx)})

    for (a, b, c) in tris:
        new_count = 0
        seen = set()
        for g in (a, b, c):
            if g not in cur_vmap and g not in seen:
                seen.add(g)
                new_count += 1
        if len(cur_verts) + new_count > MESH_MAX_VERTS or len(cur_idx) + 3 > MESH_MAX_IDX:
            flush()
            cur_vmap = {}
            cur_verts = []
            cur_idx = []
        for g in (a, b, c):
            if g not in cur_vmap:
                cur_vmap[g] = len(cur_verts)
                cur_verts.append(g)
        cur_idx += [cur_vmap[a], cur_vmap[b], cur_vmap[c]]
    flush()
    return chunks


# --------------------------------------------------------------------------
# Matrix helpers for the hierarchy oracle (column-major, engine layout:
# element(row r, col c) = m[c*4+r]; mat4_mul(a,b) applies b first).
# --------------------------------------------------------------------------

def m_ident():
    return [1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0]


def m_translate(t):
    m = m_ident()
    m[12], m[13], m[14] = t
    return m


def m_scale(s):
    m = m_ident()
    m[0], m[5], m[10] = s
    return m


def m_mul(a, b):
    out = [0.0] * 16
    for col in range(4):
        for row in range(4):
            acc = 0.0
            for k in range(4):
                acc += a[k * 4 + row] * b[col * 4 + k]
            out[col * 4 + row] = acc
    return out


def m_from_quat(q):
    """The glTF-spec rotation matrix (column-major), identical to the
    engine's quat_to_mat4 - pinned numerically below."""
    x, y, z, w = q
    x2, y2, z2 = 2 * x, 2 * y, 2 * z
    xx, xy, xz = x * x2, x * y2, x * z2
    yy, yz, zz = y * y2, y * z2, z * z2
    wx, wy, wz = w * x2, w * y2, w * z2
    return [1 - (yy + zz), xy + wz, xz - wy, 0.0,
            xy - wz, 1 - (xx + zz), yz + wx, 0.0,
            xz + wy, yz - wx, 1 - (xx + yy), 0.0,
            0.0, 0.0, 0.0, 1.0]


def m_trs(t, r, s):
    return m_mul(m_mul(m_translate(t), m_from_quat(r)), m_scale(s))


# Cross-check: the engine's quat_to_mat4 formula (quaternion.blood) must equal
# the glTF spec rotation matrix for random unit quaternions - this pins the
# convention algebraically before the Blood tests pin it numerically.
def _quat_convention_selfcheck():
    import random
    rng = random.Random(20261231)
    for _ in range(64):
        v = [rng.uniform(-1, 1) for _ in range(3)]
        n = math.sqrt(sum(c * c for c in v)) + 1.0
        q = [v[0] / n, v[1] / n, v[2] / n, 1.0 / n]
        # glTF spec formula (above)
        a = m_from_quat(q)
        # engine formula transcribed verbatim from quaternion.blood
        x, y, z, w = q
        x2, y2, z2 = x + x, y + y, z + z
        xx, xy, xz = x * x2, x * y2, x * z2
        yy, yz, zz = y * y2, y * z2, z * z2
        wx, wy, wz = w * x2, w * y2, w * z2
        b = [1.0 - (yy + zz), xy + wz, xz - wy, 0.0,
             xy - wz, 1.0 - (xx + zz), yz + wx, 0.0,
             xz + wy, yz - wx, 1.0 - (xx + yy), 0.0,
             0.0, 0.0, 0.0, 1.0]
        assert all(abs(a[i] - b[i]) < 1e-12 for i in range(16)), "quat convention drift"


_quat_convention_selfcheck()


# --------------------------------------------------------------------------
# Asset builders. Each returns (glb_bytes, expected_dict).
# --------------------------------------------------------------------------

def build_cube():
    """Unit cube; POSITION+NORMAL interleaved via byteStride=24, TEXCOORD_0
    tightly packed, u16 indices; one material with distinctive factors."""
    pos, nrm, uv, idx = cube_geometry()
    n = len(pos)
    # Interleaved pos+norm view (stride 24).
    inter = bytearray()
    for i in range(n):
        inter += struct.pack("<fff", *pos[i])
        inter += struct.pack("<fff", *nrm[i])
    uv_b = pack_f32_pair(uv)
    idx_b = pack_u16(idx)
    bv0_off, bv0_len = 0, len(inter)
    bv1_off, bv1_len = bv0_len, len(uv_b)
    bv2_off, bv2_len = bv1_off + bv1_len, len(idx_b)
    bin_data = bytes(inter) + uv_b + idx_b
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Cube", "mesh": 0}],
        "meshes": [{"name": "CubeMesh", "primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
            "material": 0,
        }]}],
        "accessors": [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 0, "byteOffset": 12, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC2"},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5123, "count": len(idx), "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": bv0_off, "byteLength": bv0_len, "byteStride": 24, "target": 34962},
            {"buffer": 0, "byteOffset": bv1_off, "byteLength": bv1_len, "target": 34962},
            {"buffer": 0, "byteOffset": bv2_off, "byteLength": bv2_len, "target": 34963},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [{
            "name": "CubeMat",
            "pbrMetallicRoughness": {
                "baseColorFactor": [0.25, 0.5, 0.75, 1.0],
                "metallicFactor": 0.25,
                "roughnessFactor": 0.75,
            },
            "emissiveFactor": [0.125, 0.0, 0.25],
        }],
    }
    exp = {
        "nodes": [("Cube", -1, 0)],
        "world": [m_ident()],
        "meshes": [{
            "vert_n": n, "idx_n": len(idx), "material": 0, "node": 0,
            "pos": pos, "nrm": nrm, "uv": uv, "idx": idx,
        }],
        "mats": [(0.25, 0.5, 0.75, 1.0, 0.25, 0.75, 0.125, 0.0, 0.25)],
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_pyramid():
    """Pyramid with math-derived side normals (f32-packed), u32 indices,
    no material (exercises the material=-1 path)."""
    pos, nrm, uv, idx = pyramid_geometry()
    n = len(pos)
    pos_b = pack_f32_triple(pos)
    nrm_b = pack_f32_triple(nrm)
    uv_b = pack_f32_pair(uv)
    idx_b = pack_u32(idx)
    o0 = 0
    o1 = o0 + len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Pyramid", "mesh": 0}],
        "meshes": [{"name": "PyrMesh", "primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
        }]}],
        "accessors": [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC2"},
            {"bufferView": 3, "byteOffset": 0, "componentType": 5125, "count": len(idx), "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": o0, "byteLength": len(pos_b)},
            {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
            {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
            {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
    }
    exp = {
        "nodes": [("Pyramid", -1, 0)],
        "world": [m_ident()],
        "meshes": [{
            "vert_n": n, "idx_n": len(idx), "material": -1, "node": 0,
            "pos": pos, "nrm": nrm, "uv": uv, "idx": idx,
        }],
        "mats": [],
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_quadstrip():
    """4-vert quad strip, u8 indices (exercises the narrow index path),
    shared-vertex UV passthrough."""
    n = len(QUAD_POS)
    pos_b = pack_f32_triple(QUAD_POS)
    nrm_b = pack_f32_triple(QUAD_NRM)
    uv_b = pack_f32_pair(QUAD_UV)
    idx_b = pack_u8(QUAD_IDX)
    o1 = len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Strip", "mesh": 0}],
        "meshes": [{"name": "StripMesh", "primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
        }]}],
        "accessors": [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC2"},
            {"bufferView": 3, "byteOffset": 0, "componentType": 5121, "count": len(QUAD_IDX), "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
            {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
            {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
            {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
    }
    exp = {
        "nodes": [("Strip", -1, 0)],
        "world": [m_ident()],
        "meshes": [{
            "vert_n": n, "idx_n": len(QUAD_IDX), "material": -1, "node": 0,
            "pos": QUAD_POS, "nrm": QUAD_NRM, "uv": QUAD_UV, "idx": QUAD_IDX,
        }],
        "mats": [],
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_hierarchy():
    """Multi-node hierarchy with distinct TRS, all EXACT in f32:
      Root  T(2,0,0)    Ry(180deg) q=(0,1,0,0)   children [Arm, Side]
      Arm   T(-1,0.5,0) Rx(180deg) q=(1,0,0,0)   mesh 0 (pyramid geo)
      Leaf  T(0,2,0)    S(0.5,0.5,0.5)           mesh 1 (quad geo)
      Side  T(0,0,3)                                    mesh 0
    World matrices are hand-derived below AND cross-checked by multiplication.
    BFS visit order (documented importer behavior): Root, Side, Arm, Leaf."""
    pyr_pos, pyr_nrm, pyr_uv, pyr_idx = pyramid_geometry()
    q_pos, q_nrm, q_uv, q_idx = QUAD_POS, QUAD_NRM, QUAD_UV, QUAD_IDX

    def mesh_payload(pos, nrm, uv, idx, ct):
        pos_b = pack_f32_triple(pos)
        nrm_b = pack_f32_triple(nrm)
        uv_b = pack_f32_pair(uv)
        idx_b = pack_u16(idx) if ct == 5123 else pack_u32(idx)
        o1 = len(pos_b)
        o2 = o1 + len(nrm_b)
        o3 = o2 + len(uv_b)
        return pos_b + nrm_b + uv_b + idx_b, [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": len(pos), "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5126, "count": len(pos), "type": "VEC3"},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": len(pos), "type": "VEC2"},
            {"bufferView": 3, "byteOffset": 0, "componentType": ct, "count": len(idx), "type": "SCALAR"},
        ], [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
            {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
            {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
            {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
        ]

    bin0, acc0, bv0 = mesh_payload(pyr_pos, pyr_nrm, pyr_uv, pyr_idx, 5123)
    bin1, acc1, bv1 = mesh_payload(q_pos, q_nrm, q_uv, q_idx, 5123)
    # Lay out: bin0 then bin1; shift bin1's view offsets AND re-point its
    # accessors at the second view group (bv0 occupies indices 0..3).
    shift = len(bin0)
    for bv in bv1:
        bv["byteOffset"] += shift
    for a in acc1:
        a["bufferView"] += len(bv0)
    bin_data = bin0 + bin1
    acc = acc0 + acc1
    bv = bv0 + bv1

    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0, 3]}],
        "nodes": [
            {"name": "Root", "translation": [2.0, 0.0, 0.0], "rotation": [0.0, 1.0, 0.0, 0.0], "children": [1]},
            {"name": "Arm", "translation": [-1.0, 0.5, 0.0], "rotation": [1.0, 0.0, 0.0, 0.0], "mesh": 0, "children": [2]},
            {"name": "Leaf", "translation": [0.0, 2.0, 0.0], "scale": [0.5, 0.5, 0.5], "mesh": 1},
            {"name": "Side", "translation": [0.0, 0.0, 3.0], "mesh": 0},
        ],
        "meshes": [
            {"name": "PyrMesh", "primitives": [{"mode": 4, "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3}]},
            {"name": "QuadMesh", "primitives": [{"mode": 4, "attributes": {"POSITION": 4, "NORMAL": 5, "TEXCOORD_0": 6}, "indices": 7}]},
        ],
        "accessors": acc,
        "bufferViews": bv,
        "buffers": [{"byteLength": len(bin_data)}],
    }

    # Hand-derived world matrices (see module docstring derivation):
    # Root local = T(2,0,0)*Ry180 -> diag(-1,1,-1), t=(2,0,0)
    w_root = [-1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, -1.0, 0, 2.0, 0, 0, 1.0]
    # Arm local = T(-1,0.5,0)*Rx180; world = Root * Arm:
    #   R = diag(-1,1,-1)*diag(1,-1,-1) = diag(-1,-1,1)
    #   t = diag(-1,1,-1)*(-1,0.5,0) + (2,0,0) = (1,0.5,0)+(2,0,0) = (3,0.5,0)
    w_arm = [-1.0, 0, 0, 0, 0, -1.0, 0, 0, 0, 0, 1.0, 0, 3.0, 0.5, 0, 1.0]
    # Leaf local = T(0,2,0)*S(0.5); world = Arm * Leaf:
    #   R = diag(-1,-1,1)*diag(0.5) = diag(-0.5,-0.5,0.5)
    #   t = diag(-1,-1,1)*(0,2,0) + (3,0.5,0) = (0,-2,0)+(3,0.5,0) = (3,-1.5,0)
    w_leaf = [-0.5, 0, 0, 0, 0, -0.5, 0, 0, 0, 0, 0.5, 0, 3.0, -1.5, 0, 1.0]
    w_side = m_translate((0.0, 0.0, 3.0))
    # Cross-check the hand derivation against explicit multiplication.
    l_root = m_trs((2.0, 0.0, 0.0), (0.0, 1.0, 0.0, 0.0), (1.0, 1.0, 1.0))
    l_arm = m_trs((-1.0, 0.5, 0.0), (1.0, 0.0, 0.0, 0.0), (1.0, 1.0, 1.0))
    l_leaf = m_trs((0.0, 2.0, 0.0), (0.0, 0.0, 0.0, 1.0), (0.5, 0.5, 0.5))
    assert all(abs(w_root[i] - l_root[i]) < 1e-12 for i in range(16)), "root world drift"
    assert all(abs(w_arm[i] - m_mul(l_root, l_arm)[i]) < 1e-12 for i in range(16)), "arm world drift"
    assert all(abs(w_leaf[i] - m_mul(w_arm, l_leaf)[i]) < 1e-12 for i in range(16)), "leaf world drift"
    assert all(abs(w_side[i] - m_translate((0.0, 0.0, 3.0))[i]) < 1e-12 for i in range(16))

    exp = {
        # BFS visit order: Root(out0), Side(out1), Arm(out2), Leaf(out3).
        # parent/mesh fields are OUTPUT-space indices (-1 = none/root).
        "nodes": [("Root", -1, -1), ("Side", -1, 0), ("Arm", 0, 0), ("Leaf", 2, 1)],
        "world": [w_root, w_side, w_arm, w_leaf],
        # Mesh records in BFS VISIT order x primitive order (documented
        # importer contract - one traversal rule for nodes AND records, and
        # parents always precede children for SceneDoc export): Side(out1),
        # Arm(out2), Leaf(out3); node fields are OUTPUT-space indices.
        # Positions below are LOCAL (pre-world-transform).
        "meshes": [
            {"vert_n": len(pyr_pos), "idx_n": len(pyr_idx), "material": -1, "node": 1,
             "pos": pyr_pos, "nrm": pyr_nrm, "uv": pyr_uv, "idx": pyr_idx},
            {"vert_n": len(pyr_pos), "idx_n": len(pyr_idx), "material": -1, "node": 2,
             "pos": pyr_pos, "nrm": pyr_nrm, "uv": pyr_uv, "idx": pyr_idx},
            {"vert_n": len(q_pos), "idx_n": len(q_idx), "material": -1, "node": 3,
             "pos": q_pos, "nrm": q_nrm, "uv": q_uv, "idx": q_idx},
        ],
        "mats": [],
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_materials():
    """Three primitives (quads at x0=-2/0/+2), materials exercising:
    full factors / empty pbrMetallicRoughness (spec defaults) / no PBR +
    emissive only."""
    pos, nrm, uv, idx = [], [], [], []
    for x0 in (-2.0, 0.0, 2.0):
        base = len(pos)
        quad = [(x0 - 0.5, -0.5, 0.0), (x0 + 0.5, -0.5, 0.0), (x0 + 0.5, 0.5, 0.0), (x0 - 0.5, 0.5, 0.0)]
        pos += quad
        nrm += [(0.0, 0.0, 1.0)] * 4
        uv += QUAD_UV
        idx += [base, base + 1, base + 2, base, base + 2, base + 3]
    n = len(pos)
    pos_b = pack_f32_triple(pos)
    nrm_b = pack_f32_triple(nrm)
    uv_b = pack_f32_pair(uv)
    # Per-primitive 0-based local indices (each primitive draws its own
    # 4-vert group via accessor byteOffset slices).
    idx = [0, 1, 2, 0, 2, 3, 0, 1, 2, 0, 2, 3, 0, 1, 2, 0, 2, 3]
    idx_b = pack_u16(idx)
    o1 = len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    # Three primitives x four attributes; each attribute stream is ONE
    # bufferView sliced by per-primitive accessors (byteOffset exercises).
    accs = []
    bvs = [
        {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
        {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
        {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
        {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
    ]
    for k in range(3):
        accs.append({"bufferView": 0, "byteOffset": k * 48, "componentType": 5126, "count": 4, "type": "VEC3"})
        accs.append({"bufferView": 1, "byteOffset": k * 48, "componentType": 5126, "count": 4, "type": "VEC3"})
        accs.append({"bufferView": 2, "byteOffset": k * 32, "componentType": 5126, "count": 4, "type": "VEC2"})
        accs.append({"bufferView": 3, "byteOffset": k * 12, "componentType": 5123, "count": 6, "type": "SCALAR"})
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "MatPlane", "mesh": 0}],
        "meshes": [{"name": "MatMesh", "primitives": [
            {"mode": 4, "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3, "material": 0},
            {"mode": 4, "attributes": {"POSITION": 4, "NORMAL": 5, "TEXCOORD_0": 6}, "indices": 7, "material": 1},
            {"mode": 4, "attributes": {"POSITION": 8, "NORMAL": 9, "TEXCOORD_0": 10}, "indices": 11, "material": 2},
        ]}],
        "accessors": accs,
        "bufferViews": bvs,
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [
            {"name": "Full", "pbrMetallicRoughness": {
                "baseColorFactor": [0.25, 0.5, 0.75, 1.0],
                "metallicFactor": 0.25,
                "roughnessFactor": 0.75,
            }, "emissiveFactor": [0.125, 0.0, 0.25]},
            {"name": "Defaults", "pbrMetallicRoughness": {}},
            {"name": "EmissiveOnly", "emissiveFactor": [1.0, 0.5, 0.0]},
        ],
    }
    exp = {
        "nodes": [("MatPlane", -1, 0)],
        "world": [m_ident()],
        "meshes": [
            {"vert_n": 4, "idx_n": 6, "material": 0, "node": 0,
             "pos": pos[0:4], "nrm": nrm[0:4], "uv": uv[0:4], "idx": idx[0:6]},
            {"vert_n": 4, "idx_n": 6, "material": 1, "node": 0,
             "pos": pos[4:8], "nrm": nrm[4:8], "uv": uv[4:8], "idx": idx[6:12]},
            {"vert_n": 4, "idx_n": 6, "material": 2, "node": 0,
             "pos": pos[8:12], "nrm": nrm[8:12], "uv": uv[8:12], "idx": idx[12:18]},
        ],
        # (albedo rgba, metallic, roughness, emission rgb)
        "mats": [
            (0.25, 0.5, 0.75, 1.0, 0.25, 0.75, 0.125, 0.0, 0.25),
            (1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0),
            (1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.5, 0.0),
        ],
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_grid():
    """Oversized primitive: 25x25 vertex grid on XZ (625 verts > 256 cap),
    1152 triangles (3456 indices) - exercises the chunk-splitting capacity
    strategy. Positions/UVs dyadic-exact; the oracle simulates the greedy
    chunking policy independently."""
    N = 25
    pos, nrm, uv = [], [], []
    for j in range(N):
        for i in range(N):
            pos.append((i / 8.0 - 1.5, 0.0, j / 8.0 - 1.5))
            nrm.append((0.0, 1.0, 0.0))
            uv.append((i / 32.0, j / 32.0))
    tris = []
    for j in range(N - 1):
        for i in range(N - 1):
            a = j * N + i
            b = a + 1
            c = a + N
            d = a + N + 1
            # Both triangles CCW from +Y (verified by cross product).
            tris.append((a, d, b))
            tris.append((a, c, d))
    idx = []
    for t in tris:
        idx += list(t)
    n = len(pos)
    pos_b = pack_f32_triple(pos)
    nrm_b = pack_f32_triple(nrm)
    uv_b = pack_f32_pair(uv)
    idx_b = pack_u16(idx)
    o1 = len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Grid", "mesh": 0}],
        "meshes": [{"name": "GridMesh", "primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
        }]}],
        "accessors": [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC3"},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC2"},
            {"bufferView": 3, "byteOffset": 0, "componentType": 5123, "count": len(idx), "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
            {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
            {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
            {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
    }
    chunks = simulate_chunks(tris)
    exp = {
        "nodes": [("Grid", -1, 0)],
        "world": [m_ident()],
        "chunks": chunks,
        "pos": pos,
        "nrm": nrm,
        "uv": uv,
        "tri_n": len(tris),
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_denorm():
    """Normalized UNSIGNED_BYTE normals decode to exact unit vectors
    (255/255=1.0, 0/255=0.0 - no double-rounding ambiguity)."""
    pos = [(-1.0, 0.0, -1.0), (1.0, 0.0, -1.0), (-1.0, 0.0, 1.0), (1.0, 0.0, 1.0)]
    # a=(-1,0,-1) b=(1,0,-1) c=(-1,0,1) d=(1,0,1): tris (a,d,b),(a,c,d) CCW +Y.
    idx = [0, 3, 1, 0, 2, 3]
    nrm_bytes = [
        (255, 0, 0),   # v0 -> (1,0,0)
        (0, 255, 0),   # v1 -> (0,1,0)
        (255, 0, 0),   # v2 -> (1,0,0)
        (0, 255, 0),   # v3 -> (0,1,0)
    ]
    uv = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)]
    pos_b = pack_f32_triple(pos)
    nrm_b = b"".join(bytes(nb) for nb in nrm_bytes)
    uv_b = pack_f32_pair(uv)
    idx_b = pack_u16(idx)
    o1 = len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Denorm", "mesh": 0}],
        "meshes": [{"name": "DenormMesh", "primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
        }]}],
        "accessors": [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": 4, "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5121, "count": 4, "type": "VEC3", "normalized": True},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": 4, "type": "VEC2"},
            {"bufferView": 3, "byteOffset": 0, "componentType": 5123, "count": 6, "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
            {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
            {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
            {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
    }
    exp = {
        "nodes": [("Denorm", -1, 0)],
        "world": [m_ident()],
        "meshes": [{
            "vert_n": 4, "idx_n": 6, "material": -1, "node": 0,
            "pos": pos,
            "nrm": [(1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (1.0, 0.0, 0.0), (0.0, 1.0, 0.0)],
            "uv": uv, "idx": idx,
        }],
        "mats": [],
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_rot90():
    """90-degree yaw about +Y via quaternion (0, sqrt2/2, 0, sqrt2/2).
    Irrational components: the test asserts AXIS LANDING within tolerance
    (+X maps to -Z, +Z maps to +X - a handedness error would flip signs),
    which is the convention witness without f32-exactness claims."""
    s = math.sqrt(0.5)
    pos = [(1.0, 0.0, 0.0), (0.0, 0.0, 0.0), (0.0, 1.0, 0.0)]
    nrm = [(0.0, 0.0, 1.0)] * 3
    uv = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0)]
    idx = [0, 1, 2]
    pos_b = pack_f32_triple(pos)
    nrm_b = pack_f32_triple(nrm)
    uv_b = pack_f32_pair(uv)
    idx_b = pack_u16(idx)
    o1 = len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Rot", "rotation": [0.0, s, 0.0, s], "mesh": 0}],
        "meshes": [{"name": "TriMesh", "primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
        }]}],
        "accessors": [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": 3, "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5126, "count": 3, "type": "VEC3"},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": 3, "type": "VEC2"},
            {"bufferView": 3, "byteOffset": 0, "componentType": 5123, "count": 3, "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
            {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
            {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
            {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
    }
    # Expected world matrix: Ry(90deg): col0 = R*(1,0,0) = (cos90,0,-sin90)=(0,0,-1)
    #                              col2 = R*(0,0,1) = (sin90,0,cos90)=(1,0,0)
    exp_world = m_from_quat((0.0, s, 0.0, s))
    exp = {
        "nodes": [("Rot", -1, 0)],
        "world": [exp_world],
        "meshes": [{
            "vert_n": 3, "idx_n": 3, "material": -1, "node": 0,
            "pos": pos, "nrm": nrm, "uv": uv, "idx": idx,
        }],
        "mats": [],
        "reports": [],
    }
    return glb_pack(jobj, bin_data), exp


def build_embedded_gltf(cube_glb):
    """.gltf JSON text with an EMBEDDED base64 data-URI buffer (the secondary
    format). Geometry identical to the cube asset - the test reuses the cube
    expectations element-wise."""
    jobj, bin_data = glb_unpack(cube_glb)
    jobj["buffers"] = [{"byteLength": len(bin_data),
                        "uri": "data:application/octet-stream;base64," + base64.b64encode(bin_data).decode("ascii")}]
    text = json.dumps(jobj, separators=(",", ":")).encode("utf-8")
    return text


# --------------------------------------------------------------------------
# Interop witness (the primitive-mode flip's payoff): spec-conformant
# EXTERNAL-style documents. Mainstream authoring tools (Blender et al.) write
# triangle primitives with mode 4 EXPLICITLY set (spec enum: 0=POINTS ...
# 4=TRIANGLES; an ABSENT mode defaults to 4). Two variants of the cube asset
# document - geometry/attributes/material IDENTICAL to the cube, so the Blood
# tests compare both imports ELEMENT-WISE against the existing cube oracle
# constants (GT_CUBE_*): a spec-conformant external file must import
# bit-identically to the internal asset.
#   A) explicit mode 4, primitive dict reordered mode-first (external writers
#      do not share our key order) + distinct generator string;
#   B) ABSENT mode - the key removed entirely; the importer must apply the
#      spec default (4) and accept.
# --------------------------------------------------------------------------

def build_interop_witness(cube_glb):
    jobj, bin_data = glb_unpack(cube_glb)
    jobj["asset"]["generator"] = "niubee-interop-witness"
    prim = jobj["meshes"][0]["primitives"][0]
    prim_a = {"mode": 4}
    for k, v in prim.items():
        if k != "mode":
            prim_a[k] = v
    jobj["meshes"][0]["primitives"][0] = prim_a
    explicit = glb_pack(jobj, bin_data)
    del jobj["meshes"][0]["primitives"][0]["mode"]
    absent = glb_pack(jobj, bin_data)
    return explicit, absent


# --------------------------------------------------------------------------
# Report-positive variants (skip-with-report behavior).
# --------------------------------------------------------------------------

def variant_ext_declared(cube_glb):
    jobj, bin_data = glb_unpack(cube_glb)
    jobj["extensionsUsed"] = ["KHR_materials_unlit"]
    return glb_pack(jobj, bin_data)


def variant_ignored_attrs(cube_glb):
    """TANGENT + COLOR_0 attributes: TANGENT PARSES since part-13 (GLTF_E_TANGENT
    domain); COLOR_0 stays ignored with a report entry. The bufferView references
    below were fixed 4->3 / 5->4 by the lead at R137 integration (the base cube
    carries THREE bufferViews 0-2, so the appended tangent/color views are 3 and 4;
    the old 4/5 references pointed acc4 at the COLOR region and acc5 out of range —
    invisible while TANGENT was ignored, latent once it parsed). The generated
    constant carries the matching hand-fix + annotation (gltf_test_data.blood);
    regeneration must reconcile that annotation block (the generator does not emit
    it) and GT_RPT_ATTR_N below is emitted as 1 to match the post-part-13 count."""
    jobj, bin_data = glb_unpack(cube_glb)
    n = jobj["accessors"][0]["count"]
    # VEC4 streams: 4 floats per vertex.
    tan = b"".join(struct.pack("<ffff", 1.0, 0.0, 0.0, 1.0) for _ in range(n))
    col = b"".join(struct.pack("<ffff", 1.0, 1.0, 1.0, 1.0) for _ in range(n))
    o_t = len(bin_data)
    o_c = o_t + len(tan)
    bin_data = bin_data + tan + col
    jobj["bufferViews"] += [
        {"buffer": 0, "byteOffset": o_t, "byteLength": len(tan)},
        {"buffer": 0, "byteOffset": o_c, "byteLength": len(col)},
    ]
    jobj["accessors"] += [
        {"bufferView": 3, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC4"},
        {"bufferView": 4, "byteOffset": 0, "componentType": 5126, "count": n, "type": "VEC4"},
    ]
    attrs = jobj["meshes"][0]["primitives"][0]["attributes"]
    attrs["TANGENT"] = 4
    attrs["COLOR_0"] = 5
    jobj["buffers"][0]["byteLength"] = len(bin_data)
    return glb_pack(jobj, bin_data)


def variant_textures(cube_glb):
    """baseColorTexture + top-level textures/samplers/images: factors kept,
    texture data skipped with report entries."""
    jobj, bin_data = glb_unpack(cube_glb)
    dummy = b"\x89PNG\r\n\x1a\n"  # arbitrary bytes; images are OUT v1 anyway
    o_d = len(bin_data)
    bin_data = bin_data + dummy
    jobj["bufferViews"].append({"buffer": 0, "byteOffset": o_d, "byteLength": len(dummy)})
    jobj["buffers"][0]["byteLength"] = len(bin_data)
    jobj["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = {"index": 0}
    jobj["samplers"] = [{"magFilter": 9728, "minFilter": 9987}]
    jobj["textures"] = [{"sampler": 0, "source": 0}]
    jobj["images"] = [{"bufferView": 3, "mimeType": "image/png"}]
    return glb_pack(jobj, bin_data)


def variant_animations(cube_glb):
    jobj, bin_data = glb_unpack(cube_glb)
    jobj["animations"] = [{"name": "UnusedAnim"}]
    return glb_pack(jobj, bin_data)


def variant_no_normal(cube_glb):
    """Primitive without NORMAL: imports with zero normals + one report."""
    jobj, bin_data = glb_unpack(cube_glb)
    attrs = jobj["meshes"][0]["primitives"][0]["attributes"]
    del attrs["NORMAL"]
    return glb_pack(jobj, bin_data)


# --------------------------------------------------------------------------
# Rejection battery. Each case: (name, input_bytes, expected_error_code).
# Error codes mirror runtime/gltf_import.blood's GLTF_E_* constants.
# --------------------------------------------------------------------------

E_TRUNCATED = 1
E_MAGIC = 2
E_VERSION = 3
E_CHUNK = 4
E_JSON = 5
E_FIELD = 6
E_BUFFER = 7
E_ACCESSOR = 8
E_COMPONENT = 9
E_ATYPE = 10
E_SPARSE = 11
E_MODE = 12
E_NO_POSITION = 13
E_EMPTY_PRIM = 14
E_INDEX = 15
E_TRS = 16
E_EXTENSION = 17
E_SKIN = 18
E_EXT_URI = 19
E_DATA_URI = 20
E_CYCLE = 22
E_STRIDE = 23
E_QUAT = 25
E_INDICES = 26


def reject_base():
    """Minimal valid GLB for rejection mutations: one quad primitive
    (tightly packed pos/norm/uv, u16 indices), one node, one material."""
    pos = [(-0.5, -0.5, 0.0), (0.5, -0.5, 0.0), (0.5, 0.5, 0.0), (-0.5, 0.5, 0.0)]
    nrm = [(0.0, 0.0, 1.0)] * 4
    uv = QUAD_UV
    idx = [0, 1, 2, 0, 2, 3]
    pos_b = pack_f32_triple(pos)
    nrm_b = pack_f32_triple(nrm)
    uv_b = pack_f32_pair(uv)
    idx_b = pack_u16(idx)
    o1 = len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-reject-base"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Q", "mesh": 0}],
        "meshes": [{"primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
            "material": 0,
        }]}],
        "accessors": [
            {"bufferView": 0, "byteOffset": 0, "componentType": 5126, "count": 4, "type": "VEC3"},
            {"bufferView": 1, "byteOffset": 0, "componentType": 5126, "count": 4, "type": "VEC3"},
            {"bufferView": 2, "byteOffset": 0, "componentType": 5126, "count": 4, "type": "VEC2"},
            {"bufferView": 3, "byteOffset": 0, "componentType": 5123, "count": 6, "type": "SCALAR"},
        ],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
            {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
            {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
            {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [{"pbrMetallicRoughness": {"baseColorFactor": [1.0, 1.0, 1.0, 1.0]}}],
    }
    return jobj, bin_data


def build_rejections(cube_glb):
    cases = []

    def add(name, data, code, force=0):
        # force=1 routes the case through the forced-GLB entry (strict
        # container contract); force=0 uses format sniffing (auto).
        cases.append((name, data, code, force))

    jb, binb = reject_base()
    base_glb = glb_pack(jb, binb)

    # --- container-level (byte surgery) ---
    add("trunc_header", base_glb[:8], E_TRUNCATED)
    # Force-GLB leg refuses a bad magic (auto mode would route it to the
    # .gltf JSON path instead - the flag pins the strict-container contract).
    add("bad_magic", b"XglT" + base_glb[4:], E_MAGIC, force=1)
    bad_ver = bytearray(base_glb)
    struct.pack_into("<I", bad_ver, 4, 1)
    add("bad_version", bytes(bad_ver), E_VERSION)
    bad_ct = bytearray(base_glb)
    struct.pack_into("<I", bad_ct, 16, 0x12345678)  # chunk0 type
    add("chunk_type", bytes(bad_ct), E_CHUNK)
    add("chunk_trunc_bin", base_glb[:-20], E_TRUNCATED)
    # Extra trailing chunk after BIN.
    extra = struct.pack("<II", 4, 0xAABBCCDD) + b"\x00\x00\x00\x00"
    add("extra_chunk", base_glb + extra, E_CHUNK)
    # JSON chunk length not a multiple of 4.
    bad_len = bytearray(base_glb)
    jlen = struct.unpack("<I", bad_len[12:16])[0]
    struct.pack_into("<I", bad_len, 12, jlen + 1)
    add("chunk_len_mod4", bytes(bad_len), E_CHUNK)
    # Malformed JSON content, SAME LENGTH (a shrinking edit would trip the
    # container truncation check before the JSON parse): "2.0" -> "2.0X
    # leaves the following bare identifier `generator` unparseable.
    bad_json = base_glb.replace(b'"2.0"', b'"2.0X', 1)
    assert len(bad_json) == len(base_glb)
    add("json_bad", bad_json, E_JSON)

    # --- JSON-schema-level (dict surgery on the reject base) ---
    import copy

    def mod(fn):
        j = copy.deepcopy(jb)
        fn(j)
        return glb_pack(j, binb)

    def m_no_scenes(j):
        del j["scenes"]

    def m_bv_overflow(j):
        j["bufferViews"][0]["byteLength"] = 100000

    def m_acc_oor(j):
        j["accessors"][0]["count"] = 99999

    def m_bad_ct_pos(j):
        j["accessors"][0]["componentType"] = 5124

    def m_sparse(j):
        j["accessors"][0]["sparse"] = {
            "count": 1,
            "indices": {"bufferView": 0, "byteOffset": 0},
            "values": {"bufferView": 0, "byteOffset": 0},
        }

    # Mode enum per glTF 2.0 spec: 0=POINTS, 1=LINES, 2=LINE_LOOP,
    # 3=LINE_STRIP, 4=TRIANGLES, 5=TRIANGLE_STRIP, 6=TRIANGLE_FAN; absent
    # defaults to 4. The engine renders TRIANGLES only, so every non-4 mode
    # (and unknown enums) refuses GLTF_E_MODE. "mode_points" was the INVERTED
    # pin from the pre-flip importer (it set 4, which that importer refused);
    # it now sets the REAL POINTS enum (0) - same intent ("non-triangle modes
    # refuse"), corrected values. See the test file header for the rationale.
    def m_mode(j):
        j["meshes"][0]["primitives"][0]["mode"] = 0

    def m_mode_lines(j):
        j["meshes"][0]["primitives"][0]["mode"] = 1

    def m_mode_line_loop(j):
        j["meshes"][0]["primitives"][0]["mode"] = 2

    def m_mode_line_strip(j):
        j["meshes"][0]["primitives"][0]["mode"] = 3

    def m_mode_tri_strip(j):
        j["meshes"][0]["primitives"][0]["mode"] = 5

    def m_mode_tri_fan(j):
        j["meshes"][0]["primitives"][0]["mode"] = 6

    def m_mode_unknown(j):
        j["meshes"][0]["primitives"][0]["mode"] = 7

    def m_no_pos(j):
        del j["meshes"][0]["primitives"][0]["attributes"]["POSITION"]

    def m_empty_prim(j):
        # glTF primitives carry no count field - the POSITION accessor's
        # count IS the primitive vertex count; zero it out.
        j["accessors"][0]["count"] = 0

    def m_scene_oor(j):
        j["scene"] = 5

    def m_mesh_oor(j):
        j["nodes"][0]["mesh"] = 7

    def m_mat_oor(j):
        j["meshes"][0]["primitives"][0]["material"] = 3

    def m_stride(j):
        j["bufferViews"][0]["byteStride"] = 4

    def m_idx_ct_float(j):
        j["accessors"][3]["componentType"] = 5126

    def m_skin(j):
        j["nodes"][0]["skin"] = 0

    def m_node_ext(j):
        j["nodes"][0]["extensions"] = {"KHR_something": {}}

    def m_draco_req(j):
        j["extensionsRequired"] = ["KHR_draco_mesh_compression"]

    def m_factor_range(j):
        j["materials"][0]["pbrMetallicRoughness"]["metallicFactor"] = 1.5

    add("no_scenes", mod(m_no_scenes), E_FIELD)
    add("bv_overflow", mod(m_bv_overflow), E_BUFFER)
    add("acc_oor", mod(m_acc_oor), E_ACCESSOR)
    add("bad_ct_position", mod(m_bad_ct_pos), E_COMPONENT)
    add("sparse_accessor", mod(m_sparse), E_SPARSE)
    add("mode_points", mod(m_mode), E_MODE)
    add("missing_position", mod(m_no_pos), E_NO_POSITION)
    add("empty_primitive", mod(m_empty_prim), E_EMPTY_PRIM)
    add("scene_oor", mod(m_scene_oor), E_INDEX)
    add("mesh_ref_oor", mod(m_mesh_oor), E_INDEX)
    add("material_ref_oor", mod(m_mat_oor), E_INDEX)
    add("stride_invalid", mod(m_stride), E_STRIDE)
    add("index_ct_float", mod(m_idx_ct_float), E_COMPONENT)
    add("node_skin", mod(m_skin), E_SKIN)
    add("node_extensions", mod(m_node_ext), E_EXTENSION)
    add("draco_required", mod(m_draco_req), E_EXTENSION)
    add("factor_out_of_range", mod(m_factor_range), E_FIELD)

    # Index VALUE out of range: patch the u16 index data to 999.
    j_idx_off = 12 + 8 + struct.unpack("<I", base_glb[12:16])[0] + 8  # past JSON chunk + BIN header
    patched = bytearray(base_glb)
    # Indices live in bufferView 3; find its offset within the bin.
    bv3 = jb["bufferViews"][3]
    struct.pack_into("<H", patched, j_idx_off + bv3["byteOffset"], 999)
    add("index_value_oor", bytes(patched), E_INDICES)

    # Non-finite-in-f32 matrix component: 1e39 is VALID JSON and finite in
    # f64 (std.json parses it) but overflows f32 to infinity -> the importer's
    # finiteness guard refuses with E_TRS. (1e400 would be rejected earlier by
    # the JSON layer itself.) Built via raw text surgery on a compact document
    # so the container lengths match the (longer) content - a length-changing
    # edit on a packed GLB would trip the chunk-framing checks first.
    nan_j = copy.deepcopy(jb)
    del nan_j["nodes"][0]["mesh"]
    nan_text = json.dumps(nan_j, separators=(",", ":"))
    nan_text = nan_text.replace('"name":"Q"', '"name":"Q","matrix":[1e39,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]', 1)
    nan_glb = glb_pack_raw(nan_text, binb)
    add("nan_matrix", nan_glb, E_TRS)

    # Zero-length rotation quaternion (raw-text surgery: length-changing
    # edits on a packed GLB would trip the chunk-framing checks first).
    zq_j = copy.deepcopy(jb)
    zq_text = json.dumps(zq_j, separators=(",", ":"))
    zq_text = zq_text.replace('"name":"Q"', '"name":"Q","rotation":[0,0,0,0]', 1)
    zq_glb = glb_pack_raw(zq_text, binb)
    add("zero_quat", zq_glb, E_QUAT)

    # Node cycle: node0 <-> node1 (custom minimal doc, no buffers needed).
    cyc_j = {
        "asset": {"version": "2.0"},
        "scenes": [{"nodes": [0]}],
        "nodes": [{"children": [1]}, {"children": [0]}],
    }
    add("node_cycle", glb_pack(cyc_j, b""), E_CYCLE)

    # Double parent: node2 claimed by both node0 and node1.
    dp_j = {
        "asset": {"version": "2.0"},
        "scenes": [{"nodes": [0]}],
        "nodes": [{"children": [1, 2]}, {"children": [2]}, {"name": "c"}],
    }
    add("double_parent", glb_pack(dp_j, b""), E_CYCLE)

    # .gltf external buffer URI (OUT v1 - caller must inline).
    ext_j = copy.deepcopy(jb)
    ext_j["buffers"] = [{"byteLength": len(binb), "uri": "quad.bin"}]
    add("external_uri", json.dumps(ext_j, separators=(",", ":")).encode("utf-8"), E_EXT_URI)

    # Malformed data URI.
    bad_uri_j = copy.deepcopy(jb)
    bad_uri_j["buffers"] = [{"byteLength": len(binb), "uri": "data:application/octet-stream;base64,@@@@"}]
    add("bad_data_uri", json.dumps(bad_uri_j, separators=(",", ":")).encode("utf-8"), E_DATA_URI)

    # Mode-enumeration battery (appended AFTER the original 32 cases so every
    # pre-existing RJ index keeps its slot; only RJ13's payload flips). The
    # full non-TRIANGLES enum refuses fail-closed, plus one unknown-enum case
    # pinning the fail-closed stance on out-of-spec values.
    add("mode_lines", mod(m_mode_lines), E_MODE)
    add("mode_line_loop", mod(m_mode_line_loop), E_MODE)
    add("mode_line_strip", mod(m_mode_line_strip), E_MODE)
    add("mode_tri_strip", mod(m_mode_tri_strip), E_MODE)
    add("mode_tri_fan", mod(m_mode_tri_fan), E_MODE)
    add("mode_unknown_enum", mod(m_mode_unknown), E_MODE)

    return cases


# --------------------------------------------------------------------------
# Demo scene asset (experiments/gltf-demo). Layout (world space, root node
# translates +0.25 Y so the demo also witnesses hierarchy composition):
#   Root "SceneRoot" T(0, 0.25, 0)
#     child "CubeNode"   mesh prim 0: unit cube center (0,0.5,0) h=0.5, RED uv half
#     child "PyrNode"    mesh prim 1: pyramid base center (-1.5,0,0) half 0.5,
#                       apex (-0.3,1.5,0) (asymmetric +X offset - orientation
#                       witness), GREEN uv half
#     child "QuadNode"   mesh prim 2: two 1x1 quads at x=-3.2 (normal +Z,
#                       LIT) and x=+3.2 (normal -Z, DARK) - normal-direction
#                       witness; RED uv half
#   Materials: 0 red-ish, 1 green-ish (factor values printed as demo witnesses;
#   the sw3d lane colors from the demo's custom atlas instead).
# --------------------------------------------------------------------------

DEMO_ROOT_T = (0.0, 0.25, 0.0)


def build_demo_scene():
    pos, nrm, uv, idx = [], [], [], []
    prim_spans = []  # (vert_start, idx_start, vert_n, idx_n)

    def add_part(p, n_, u, i):
        vs = len(pos)
        is_ = len(idx)
        pos.extend(p)
        nrm.extend(n_)
        uv.extend(u)
        idx.extend(i)
        prim_spans.append((vs, is_, len(p), len(i)))

    # Primitive 0: cube (RED uv region: u in [0.05,0.45]).
    cube_pos, cube_nrm, _, cube_idx = cube_geometry()
    cube_pos = [(x, y + 0.5, z) for (x, y, z) in cube_pos]  # center (0,0.5,0)
    cube_uv = []
    for _ in range(6):
        for (uu, vv) in CUBE_FACE_UVS:
            cube_uv.append((0.05 + 0.4 * uu, 0.05 + 0.9 * vv))
    add_part(cube_pos, cube_nrm, cube_uv, cube_idx)

    # Primitive 1: asymmetric pyramid (GREEN uv region: u in [0.55,0.95]).
    # Base center (-1.5,0,0), half-base 0.5, apex (-0.3,1.5,0).
    bc = (-1.5, 0.0, 0.0)
    apex = (-0.3, 1.5, 0.0)
    base = [(bc[0] - 0.5, 0.0, bc[2] - 0.5), (bc[0] + 0.5, 0.0, bc[2] - 0.5),
            (bc[0] + 0.5, 0.0, bc[2] + 0.5), (bc[0] - 0.5, 0.0, bc[2] + 0.5)]
    sides = [
        (base[3], base[2]),
        (base[2], base[1]),
        (base[1], base[0]),
        (base[0], base[3]),
    ]
    p_pos, p_nrm, p_uv, p_idx = [], [], [], []
    for a, b in sides:
        # Outward normal from the actual (asymmetric) geometry.
        n = norm3(_cross(_sub(b, a), _sub(apex, a)))
        basei = len(p_pos)
        p_pos += [a, b, apex]
        p_nrm += [n, n, n]
        p_uv += [(0.55, 0.05), (0.95, 0.05), (0.75, 0.95)]
        p_idx += [basei, basei + 1, basei + 2]
    n_down = (0.0, -1.0, 0.0)
    basei = len(p_pos)
    p_pos += [base[0], base[2], base[3]]
    p_nrm += [n_down, n_down, n_down]
    p_uv += [(0.55, 0.05), (0.95, 0.95), (0.55, 0.95)]
    p_idx += [basei, basei + 1, basei + 2]
    basei = len(p_pos)
    p_pos += [base[0], base[1], base[2]]
    p_nrm += [n_down, n_down, n_down]
    p_uv += [(0.55, 0.05), (0.95, 0.05), (0.95, 0.95)]
    p_idx += [basei, basei + 1, basei + 2]
    add_part(p_pos, p_nrm, p_uv, p_idx)

    # Primitive 2: bright/dark quads (RED uv region).
    q_pos, q_nrm, q_uv, q_idx = [], [], [], []
    for x0, nz in ((-3.2, 1.0), (3.2, -1.0)):
        basei = len(q_pos)
        q_pos += [(x0 - 0.5, 0.0, 0.0), (x0 + 0.5, 0.0, 0.0), (x0 + 0.5, 1.0, 0.0), (x0 - 0.5, 1.0, 0.0)]
        q_nrm += [(0.0, 0.0, nz)] * 4
        q_uv += [(0.05, 0.05), (0.45, 0.05), (0.45, 0.95), (0.05, 0.95)]
        if nz > 0.0:
            q_idx += [basei, basei + 1, basei + 2, basei, basei + 2, basei + 3]
        else:
            # Reverse winding so the geometry faces -Z consistently with the
            # stored normal (no backface inconsistency in any lane).
            q_idx += [basei, basei + 2, basei + 1, basei, basei + 3, basei + 2]
    add_part(q_pos, q_nrm, q_uv, q_idx)

    # Per-part streams packed independently: a glTF NODE draws ALL
    # primitives of its mesh, so each visual part (cube / pyramid / quads)
    # must be its OWN mesh with its own accessors + bufferViews, bound by
    # exactly one node.
    part_geo = []
    for (vs, is_, vn, inn) in prim_spans:
        part_geo.append((pos[vs:vs + vn], nrm[vs:vs + vn], uv[vs:vs + vn], idx[is_:is_ + inn]))
    bin_data = b""
    accs = []
    bvs = []
    for k, (pp, pn, pu, pi) in enumerate(part_geo):
        pp_b = pack_f32_triple(pp)
        pn_b = pack_f32_triple(pn)
        pu_b = pack_f32_pair(pu)
        pi_b = pack_u16(pi)
        base = len(bin_data)
        bin_data += pp_b + pn_b + pu_b + pi_b
        b0 = len(bvs)
        bvs.append({"buffer": 0, "byteOffset": base, "byteLength": len(pp_b)})
        bvs.append({"buffer": 0, "byteOffset": base + len(pp_b), "byteLength": len(pn_b)})
        bvs.append({"buffer": 0, "byteOffset": base + len(pp_b) + len(pn_b), "byteLength": len(pu_b)})
        bvs.append({"buffer": 0, "byteOffset": base + len(pp_b) + len(pn_b) + len(pu_b), "byteLength": len(pi_b)})
        accs.append({"bufferView": b0, "byteOffset": 0, "componentType": 5126, "count": len(pp), "type": "VEC3"})
        accs.append({"bufferView": b0 + 1, "byteOffset": 0, "componentType": 5126, "count": len(pn), "type": "VEC3"})
        accs.append({"bufferView": b0 + 2, "byteOffset": 0, "componentType": 5126, "count": len(pu), "type": "VEC2"})
        accs.append({"bufferView": b0 + 3, "byteOffset": 0, "componentType": 5123, "count": len(pi), "type": "SCALAR"})
    meshes = []
    for k in range(len(part_geo)):
        meshes.append({
            "name": "Part%d" % k,
            "primitives": [{
                "mode": 4,
                "attributes": {"POSITION": k * 4, "NORMAL": k * 4 + 1, "TEXCOORD_0": k * 4 + 2},
                "indices": k * 4 + 3,
                "material": 0 if k != 1 else 1,
            }],
        })
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [
            {"name": "SceneRoot", "translation": list(DEMO_ROOT_T), "children": [1, 2, 3]},
            {"name": "CubeNode", "mesh": 0},
            {"name": "PyrNode", "mesh": 1},
            {"name": "QuadNode", "mesh": 2},
        ],
        "meshes": meshes,
        "accessors": accs,
        "bufferViews": bvs,
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [
            {"name": "RedMat", "pbrMetallicRoughness": {
                "baseColorFactor": [0.78, 0.16, 0.16, 1.0],
                "metallicFactor": 0.0,
                "roughnessFactor": 0.8,
            }},
            {"name": "GreenMat", "pbrMetallicRoughness": {
                "baseColorFactor": [0.16, 0.63, 0.24, 1.0],
                "metallicFactor": 0.0,
                "roughnessFactor": 0.6,
            }},
        ],
    }
    glb = glb_pack(jobj, bin_data)
    # Demo witnesses the generator authors (the demo hardcodes these as its
    # independent expectations):
    #   apex local (-0.3,1.5,0) -> world (-0.3,1.75,0) via root T(0,0.25,0)
    #   mirrored-apex trap position (+0.3,1.75,0) must stay background
    #   bright quad center (-3.2,0.75,0), dark quad center (3.2,0.75,0)
    info = {
        "apex_world": (-0.3, 1.75, 0.0),
        "mirror_world": (0.3, 1.75, 0.0),
        "bright_center": (-3.2, 0.75, 0.0),
        "dark_center": (3.2, 0.75, 0.0),
        "cube_center": (0.0, 0.75, 0.0),
    }
    return glb, info


def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


# --------------------------------------------------------------------------
# Blood emitters.
# --------------------------------------------------------------------------

def emit_bytes(name, data, per_line=20, indent="    "):
    lines = ["pub const %s: [u8; %d] = [" % (name, len(data))]
    for i in range(0, len(data), per_line):
        chunk = data[i:i + per_line]
        lines.append(indent + ", ".join("0x%02X" % b for b in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


def emit_f32_array(name, vals, per_line=8, indent="    "):
    lines = ["pub const %s: [f32; %d] = [" % (name, len(vals))]
    for i in range(0, len(vals), per_line):
        chunk = vals[i:i + per_line]
        lines.append(indent + ", ".join(lit_f32(v) for v in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


def emit_u16_array(name, vals, per_line=16, indent="    "):
    lines = ["pub const %s: [u16; %d] = [" % (name, len(vals))]
    for i in range(0, len(vals), per_line):
        chunk = vals[i:i + per_line]
        lines.append(indent + ", ".join("%du16" % v for v in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


def emit_u64_array(name, vals, per_line=12, indent="    "):
    lines = ["pub const %s: [u64; %d] = [" % (name, len(vals))]
    for i in range(0, len(vals), per_line):
        chunk = vals[i:i + per_line]
        lines.append(indent + ", ".join("%du64" % v for v in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


def main():
    os.makedirs(ASSET_DIR, exist_ok=True)
    out = []
    W = out.append

    W("// --------------------------------------------------------------------")
    W("// GENERATED FILE - DO NOT EDIT BY HAND.")
    W("// Regenerate (repo root):  python3 scripts/gen-test-glb.py")
    W("//")
    W("// Oracle constants for runtime/gltf_import_tests.blood (Arc A glTF 2.0")
    W("// import pipeline). Every expectation here is computed INDEPENDENTLY of")
    W("// the Blood importer: hand-authored geometry tables, hand-derived world")
    W("// matrices (cross-checked by explicit multiplication in the generator),")
    W("// and a separate Python chunking oracle for the capacity strategy.")
    W("// Non-dyadic floats are packed as f32 by the generator and emitted as")
    W("// exact-round-trip decimal literals - the importer must byte-copy them.")
    W("//")
    W("// Primitive modes: every asset below states mode 4 (TRIANGLES) per the")
    W("// glTF 2.0 spec enum (0=POINTS ... 4=TRIANGLES; absent defaults to 4).")
    W("// The interop-witness pair additionally pins the external-style forms:")
    W("// explicit mode 4 and an ABSENT mode (spec default applies).")
    W("// --------------------------------------------------------------------")
    W("")
    W("namespace niubee.runtime")
    W("")

    assets = {}
    cube_glb, cube_exp = build_cube()
    assets["CUBE"] = (cube_glb, cube_exp)
    pyr_glb, pyr_exp = build_pyramid()
    assets["PYRAMID"] = (pyr_glb, pyr_exp)
    qs_glb, qs_exp = build_quadstrip()
    assets["QUADSTRIP"] = (qs_glb, qs_exp)
    hier_glb, hier_exp = build_hierarchy()
    assets["HIERARCHY"] = (hier_glb, hier_exp)
    mat_glb, mat_exp = build_materials()
    assets["MATERIALS"] = (mat_glb, mat_exp)
    grid_glb, grid_exp = build_grid()
    assets["GRID"] = (grid_glb, grid_exp)
    dn_glb, dn_exp = build_denorm()
    assets["DENORM"] = (dn_glb, dn_exp)
    rot_glb, rot_exp = build_rot90()
    assets["ROT90"] = (rot_glb, rot_exp)

    # Write the inspectable .glb artifacts.
    for fname, data in [
        ("cube.glb", cube_glb), ("pyramid.glb", pyr_glb), ("quadstrip.glb", qs_glb),
        ("hierarchy.glb", hier_glb), ("materials.glb", mat_glb), ("grid.glb", grid_glb),
        ("denorm.glb", dn_glb), ("rot90.glb", rot_glb),
    ]:
        with open(os.path.join(ASSET_DIR, fname), "wb") as f:
            f.write(data)

    # ---- simple-geometry assets (cube/pyramid/quadstrip/denorm/rot90) ----
    # Expected streams come from the CHUNKING ORACLE (the importer always
    # runs primitives through the chunker: vertices land in per-chunk
    # first-appearance order, indices remap chunk-local). For assets whose
    # index stream is already first-appearance-ordered the oracle output is
    # the identity of the authored table - asserted here as a self-check.
    for tag, (glb, exp) in assets.items():
        if tag in ("GRID", "HIERARCHY", "MATERIALS"):
            continue
        W("// ---- %s ----" % tag.lower())
        W(emit_bytes("GT_%s_GLB" % tag, glb))
        W("")
        e = exp["meshes"][0]
        tris = [tuple(e["idx"][i:i + 3]) for i in range(0, len(e["idx"]), 3)]
        chunks = simulate_chunks(tris)
        assert len(chunks) == 1, "%s: expected single chunk, got %d" % (tag, len(chunks))
        c0 = chunks[0]
        e_pos = []
        e_nrm = []
        e_uv = []
        for g in c0["verts"]:
            e_pos += list(e["pos"][g])
            e_nrm += list(e["nrm"][g])
            e_uv += list(e["uv"][g])
        e_idx = list(c0["idx"])
        # Self-check: when the chunker's vertex order IS the authored order
        # (first-appearance-ordered index streams), the oracle output must
        # equal the authored tables exactly - no silent drift. Assets with
        # non-identity ordering (denorm) legitimately differ here.
        authored_pos = [c for v in e["pos"] for c in v]
        if c0["verts"] == list(range(len(e["pos"]))):
            assert e_pos == authored_pos, "%s: oracle drift on identity asset" % tag
            assert e_idx == e["idx"], "%s: index drift on identity asset" % tag
        W(emit_f32_array("GT_%s_POS" % tag, e_pos))
        W(emit_f32_array("GT_%s_NRM" % tag, e_nrm))
        W(emit_f32_array("GT_%s_UV" % tag, e_uv))
        W(emit_u16_array("GT_%s_IDX" % tag, e_idx))
        W("")
        W("pub const GT_%s_VERT_N: u64 = %du64" % (tag, len(c0["verts"])))
        W("pub const GT_%s_IDX_N: u64 = %du64" % (tag, len(e_idx)))
        W("pub const GT_%s_MATERIAL: i64 = %di64" % (tag, e["material"]))
        # Node expectations (single-node assets).
        nm, parent, mesh = exp["nodes"][0]
        W('pub const GT_%s_NODE_NAME: str = "%s"' % (tag, nm))
        W("pub const GT_%s_NODE_PARENT: i64 = %di64" % (tag, parent))
        W("pub const GT_%s_NODE_MESH: i64 = %di64" % (tag, mesh))
        W(emit_f32_array("GT_%s_WORLD" % tag, exp["world"][0]))
        W("")
        if exp["mats"]:
            m = exp["mats"][0]
            W("pub const GT_%s_MAT_COUNT: u64 = %du64" % (tag, len(exp["mats"])))
            for i, mm in enumerate(exp["mats"]):
                W("pub const GT_%s_MAT%d_ALBEDO: [f32; 4] = [%s]" % (tag, i, ", ".join(lit_f32(v) for v in mm[0:4])))
                W("pub const GT_%s_MAT%d_METALLIC: f32 = %s" % (tag, i, lit_f32(mm[4])))
                W("pub const GT_%s_MAT%d_ROUGHNESS: f32 = %s" % (tag, i, lit_f32(mm[5])))
                W("pub const GT_%s_MAT%d_EMISSION: [f32; 3] = [%s]" % (tag, i, ", ".join(lit_f32(v) for v in mm[6:9])))
            W("")

    # ---- rot90 tolerance witness ----
    W("// ---- ROT90 axis-landing tolerances (irrational quaternion) ----")
    W("// Ry(+90deg): +X -> -Z (col0 = (0,0,-1)), +Z -> +X (col2 = (1,0,0)).")
    W("pub const GT_ROT90_COL0_X: f32 = %s" % lit_f32(0.0))
    W("pub const GT_ROT90_COL0_Z: f32 = %s" % lit_f32(-1.0))
    W("pub const GT_ROT90_COL2_X: f32 = %s" % lit_f32(1.0))
    W("pub const GT_ROT90_COL2_Z: f32 = %s" % lit_f32(0.0))
    W("pub const GT_ROT90_TOL: f32 = 0.000001f32")
    W("")

    # ---- hierarchy ----
    W("// ---- HIERARCHY (BFS visit order: Root, Side, Arm, Leaf) ----")
    he = assets["HIERARCHY"][1]
    W(emit_bytes("GT_HIERARCHY_GLB", assets["HIERARCHY"][0]))
    W("")
    W("pub const GT_HIERARCHY_NODE_N: u64 = %du64" % len(he["nodes"]))
    names = ", ".join('"%s"' % n for (n, _, _) in he["nodes"])
    W("pub const GT_HIERARCHY_NAMES: [str; %d] = [%s]" % (len(he["nodes"]), names))
    W(emit_u16_array("GT_HIERARCHY_PARENTS", [65535 if p < 0 else p for (_, p, _) in he["nodes"]]))
    W(emit_u16_array("GT_HIERARCHY_MESHES", [m if m >= 0 else 65535 for (_, _, m) in he["nodes"]]))
    flat_world = [c for m in he["world"] for c in m]
    W(emit_f32_array("GT_HIERARCHY_WORLDS", flat_world))
    # Mesh record expectations (BFS visit order x primitive order:
    # rec0=Side-pyr, rec1=Arm-pyr, rec2=Leaf-quad).
    W("pub const GT_HIERARCHY_MESHREC_N: u64 = %du64" % len(he["meshes"]))
    W(emit_u16_array("GT_HIERARCHY_MESHREC_NODE", [r["node"] for r in he["meshes"]]))
    W(emit_u16_array("GT_HIERARCHY_MESHREC_MAT", [r["material"] + 1 for r in he["meshes"]]))
    W(emit_u64_array("GT_HIERARCHY_MESHREC_VN", [r["vert_n"] for r in he["meshes"]]))
    W(emit_u64_array("GT_HIERARCHY_MESHREC_IN", [r["idx_n"] for r in he["meshes"]]))
    # Local-space geometry per distinct primitive (pyramid = rec0/rec1,
    # quad = rec2).
    W(emit_f32_array("GT_HIERARCHY_REC_PYR_POS", [c for v in he["meshes"][0]["pos"] for c in v]))
    W(emit_u16_array("GT_HIERARCHY_REC_PYR_IDX", he["meshes"][0]["idx"]))
    W(emit_f32_array("GT_HIERARCHY_REC_QUAD_POS", [c for v in he["meshes"][2]["pos"] for c in v]))
    W(emit_u16_array("GT_HIERARCHY_REC_QUAD_IDX", he["meshes"][2]["idx"]))
    W("")

    # ---- materials ----
    W("// ---- MATERIALS (3 primitives x 3 materials) ----")
    me = assets["MATERIALS"][1]
    W(emit_bytes("GT_MATERIALS_GLB", assets["MATERIALS"][0]))
    W("")
    W("pub const GT_MATERIALS_MAT_N: u64 = %du64" % len(me["mats"]))
    for i, mm in enumerate(me["mats"]):
        W("pub const GT_MATERIALS_MAT%d_ALBEDO: [f32; 4] = [%s]" % (i, ", ".join(lit_f32(v) for v in mm[0:4])))
        W("pub const GT_MATERIALS_MAT%d_METALLIC: f32 = %s" % (i, lit_f32(mm[4])))
        W("pub const GT_MATERIALS_MAT%d_ROUGHNESS: f32 = %s" % (i, lit_f32(mm[5])))
        W("pub const GT_MATERIALS_MAT%d_EMISSION: [f32; 3] = [%s]" % (i, ", ".join(lit_f32(v) for v in mm[6:9])))
    W("pub const GT_MATERIALS_REC_N: u64 = %du64" % len(me["meshes"]))
    W(emit_u16_array("GT_MATERIALS_REC_MAT", [r["material"] for r in me["meshes"]]))
    W(emit_u64_array("GT_MATERIALS_REC_VN", [r["vert_n"] for r in me["meshes"]]))
    W(emit_u64_array("GT_MATERIALS_REC_IN", [r["idx_n"] for r in me["meshes"]]))
    all_pos = [c for r in me["meshes"] for v in r["pos"] for c in v]
    all_idx = [i for r in me["meshes"] for i in r["idx"]]
    W(emit_f32_array("GT_MATERIALS_ALL_POS", all_pos))
    W(emit_u16_array("GT_MATERIALS_ALL_IDX", all_idx))
    W("")

    # ---- grid (chunking oracle) ----
    W("// ---- GRID (oversized primitive; chunking oracle output) ----")
    ge = assets["GRID"][1]
    W(emit_bytes("GT_GRID_GLB", assets["GRID"][0]))
    W("")
    chunks = ge["chunks"]
    W("pub const GT_GRID_CHUNK_N: u64 = %du64" % len(chunks))
    W("pub const GT_GRID_TRI_N: u64 = %du64" % ge["tri_n"])
    W(emit_u64_array("GT_GRID_CHUNK_VN", [len(c["verts"]) for c in chunks]))
    W(emit_u64_array("GT_GRID_CHUNK_IN", [len(c["idx"]) for c in chunks]))
    # Flattened per-chunk vertex POSITIONS (proves seam duplication + mapping)
    # and LOCAL indices (proves remapping).
    chunk_pos = []
    chunk_idx = []
    for c in chunks:
        for g in c["verts"]:
            chunk_pos += list(ge["pos"][g])
        chunk_idx += c["idx"]
    W(emit_f32_array("GT_GRID_CHUNK_POS", chunk_pos))
    W(emit_u16_array("GT_GRID_CHUNK_IDX", chunk_idx))
    W("")

    # ---- embedded .gltf positive control ----
    W("// ---- EMBEDDED .GLTF (data-URI buffer; geometry identical to cube) ----")
    emb = build_embedded_gltf(cube_glb)
    W(emit_bytes("GT_EMBEDDED_GLTF", emb))
    W("")

    # ---- interop witness (spec-conformant external-style mode encoding) ----
    W("// ---- INTEROP WITNESS (external-style GLBs; geometry identical to the")
    W("// cube asset - the tests compare BOTH imports element-wise against the")
    W("// cube oracle constants GT_CUBE_*) ----")
    iw_explicit, iw_absent = build_interop_witness(cube_glb)
    W(emit_bytes("GT_INTEROP_EXPLICIT_GLB", iw_explicit))
    W("")
    W(emit_bytes("GT_INTEROP_ABSENT_GLB", iw_absent))
    W("")

    # ---- report positives ----
    W("// ---- REPORT POSITIVES (skip-with-report behavior) ----")
    W(emit_bytes("GT_RPT_EXT_GLB", variant_ext_declared(cube_glb)))
    W("pub const GT_RPT_EXT_N: u64 = 1u64")
    W("")
    W(emit_bytes("GT_RPT_ATTR_GLB", variant_ignored_attrs(cube_glb)))
    W("pub const GT_RPT_ATTR_N: u64 = 1u64")
    W("")
    W(emit_bytes("GT_RPT_TEX_GLB", variant_textures(cube_glb)))
    W("pub const GT_RPT_TEX_N: u64 = 2u64")
    W("")
    W(emit_bytes("GT_RPT_ANIM_GLB", variant_animations(cube_glb)))
    W("pub const GT_RPT_ANIM_N: u64 = 1u64")
    W("")
    W(emit_bytes("GT_RPT_NONRM_GLB", variant_no_normal(cube_glb)))
    W("pub const GT_RPT_NONRM_N: u64 = 1u64")
    W("")

    # ---- rejection battery ----
    W("// ---- REJECTION BATTERY (each case: bytes + expected fail-closed code) ----")
    W("// FORCE=1 routes the case through the forced-GLB entry (strict container");
    W("// contract); FORCE=0 uses format sniffing (auto).")
    rejects = build_rejections(cube_glb)
    W("pub const GT_REJECT_N: u64 = %du64" % len(rejects))
    W("")
    for i, (name, data, code, force) in enumerate(rejects):
        W("// case %d: %s -> code %d" % (i, name, code))
        W('pub const GT_RJ%d_NAME: str = "%s"' % (i, name))
        W("pub const GT_RJ%d_CODE: u64 = %du64" % (i, code))
        W("pub const GT_RJ%d_FORCE: u64 = %du64" % (i, force))
        W(emit_bytes("GT_RJ%d_BYTES" % i, data, per_line=24))
        W("")

    with open(TEST_DATA, "w") as f:
        f.write("\n".join(out) + "\n")
    print("wrote %s (%d bytes, %d reject cases)" % (TEST_DATA, os.path.getsize(TEST_DATA), len(rejects)))

    # ---- demo data file ----
    demo_glb, demo_info = build_demo_scene()
    with open(os.path.join(ASSET_DIR, "demo_scene.glb"), "wb") as f:
        f.write(demo_glb)
    d = []
    d.append("// --------------------------------------------------------------------")
    d.append("// GENERATED FILE - DO NOT EDIT BY HAND.")
    d.append("// Regenerate (repo root):  python3 scripts/gen-test-glb.py")
    d.append("//")
    d.append("// The demo scene's GLB bytes, embedded so experiments/gltf-demo stays")
    d.append("// pure (no filesystem) and wasip1-capable. Witness constants below are")
    d.append("// the generator's INDEPENDENT expectations (hardcoded again in the demo")
    d.append("// source as literals - see build_demo_scene in scripts/gen-test-glb.py).")
    d.append("// --------------------------------------------------------------------")
    d.append("")
    d.append("namespace gltf.demo")
    d.append("")
    d.append(emit_bytes("GD_SCENE_GLB", demo_glb))
    d.append("")
    ax, ay, az = demo_info["apex_world"]
    d.append("/// Expected apex WORLD position (asymmetric pyramid apex + root T).")
    d.append("pub const GD_APEX_WORLD: [f32; 3] = [%s, %s, %s]" % (lit_f32(ax), lit_f32(ay), lit_f32(az)))
    mx, my, mz = demo_info["mirror_world"]
    d.append("/// Mirrored-apex trap position: must stay background (orientation witness).")
    d.append("pub const GD_MIRROR_WORLD: [f32; 3] = [%s, %s, %s]" % (lit_f32(mx), lit_f32(my), lit_f32(mz)))
    bx, by, bz = demo_info["bright_center"]
    d.append("/// Lit quad center (normal +Z toward the light).")
    d.append("pub const GD_BRIGHT_CENTER: [f32; 3] = [%s, %s, %s]" % (lit_f32(bx), lit_f32(by), lit_f32(bz)))
    dx, dy, dz = demo_info["dark_center"]
    d.append("/// Dark quad center (normal -Z away from the light).")
    d.append("pub const GD_DARK_CENTER: [f32; 3] = [%s, %s, %s]" % (lit_f32(dx), lit_f32(dy), lit_f32(dz)))
    cx, cy, cz = demo_info["cube_center"]
    d.append("/// Cube center (ink sanity probe).")
    d.append("pub const GD_CUBE_CENTER: [f32; 3] = [%s, %s, %s]" % (lit_f32(cx), lit_f32(cy), lit_f32(cz)))
    d.append("")
    d.append("/// Node/mesh/material counts the import must produce.")
    d.append("pub const GD_NODE_N: u64 = 4u64")
    d.append("pub const GD_MESHREC_N: u64 = 3u64")
    d.append("pub const GD_MAT_N: u64 = 2u64")
    with open(DEMO_DATA, "w") as f:
        f.write("\n".join(d) + "\n")
    print("wrote %s (%d bytes)" % (DEMO_DATA, os.path.getsize(DEMO_DATA)))
    print("wrote demo assets to %s" % ASSET_DIR)


if __name__ == "__main__":
    main()
