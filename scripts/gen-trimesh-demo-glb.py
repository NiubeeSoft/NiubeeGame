#!/usr/bin/env python3
"""Reference-asset generator for the trimesh-demo level fixture (mesh-collision
arc W4, R240).

Stdlib-only (struct/json/os/sys) so regeneration is trivial on any python3.
Generates ONE artifact:

  experiments/trimesh-demo/glb_terrain_data.blood - the demo's GLB bytes as a
  const array plus the generator's INDEPENDENT oracle expectations (vertex
  counts, triangle counts, key world-position vertex tables emitted as
  exact-round-trip f32 literals). The demo embeds the asset so it stays pure
  (no filesystem) and wasip1-capable; the oracle literals are hardcoded again
  in the demo source ONLY as the shell-side grep contract - the in-binary
  witnesses compare the IMPORTED mesh against these generator values
  element-wise (the gen-test-glb.py discipline: expectations are never output
  of the Blood importer).

Regenerate (repo root):
    python3 scripts/gen-trimesh-demo-glb.py

THE FIXTURE - a walkable/collidable LEVEL SURFACE in one GLB, two primitives
(one mesh, two primitives -> TWO GltfMeshRec records -> TWO trimesh statics
through the importer auto-wiring seam):

  Primitive 0 "TerrainMesh" (44 verts / 22 tris): the level proper -
    - FLOOR:    quad y=0 over x in [-6,6], z in [-4,4], normal +y.
    - VALLEY:   a concave gutter - vertical walls at x=-1.5 (normal +x) and
                x=+1.5 (normal -x), y in [0,1], z in [0,3]; the floor IS the
                gutter bottom (exterior-collision containment class).
    - STAIRCASE: three treads (y=1.5/1.0/0.5, x in [2,3]/[3,4]/[4,5],
                z in [-3,-1]) joined by three risers (x=3/4/5, normal -x,
                facing the descending approach side).
    - RIDGE:    a triangular ridge (apex edge x=-3.5 y=1.2 along z in [-3,-1];
                0.8-grade slopes down to x=-5 and x=-2) - the capsule slide.
  Primitive 1 "CatchMesh" (4 verts / 2 tris): a long catchment strip y=0,
    x in [6,40], z in [-4,4] - contiguous with the floor's +x edge; the
    capsule's ride-out lane (the engine carries NO rolling resistance, so the
    slide witness needs runway - the W2 W5 catchment pattern).

WINDING CONTRACT (the load-bearing seam property, pinned per-triangle below):
every face winds CCW-from-the-playable-region so the kernel's winding-derived
outward normal n_t = normalize(cross(b-a, c-a)) points TOWARD the air side -
the terrain convention the W2 reference-oracle soundness contract requires
(trimesh_collider.blood W2 banner). glTF 2.0 mandates CCW front faces and the
engine shares the convention (right-handed, +Y up, no axis flip - the
gen-test-glb.py docstring), so the importer path is sound BY CONSTRUCTION;
this generator ASSERTS it per triangle (computed normal . authored normal >
0.99) so a fixture edit can never silently ship an inverted face.

Coordinate conventions: glTF 2.0 right-handed, +Y up, CCW front faces,
column-major node.matrix; identity node transform (world == local).
"""

import json
import math
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "experiments", "trimesh-demo", "glb_terrain_data.blood")

# --------------------------------------------------------------------------
# f32 helpers (the gen-test-glb.py idiom): every expected float is packed
# through struct so the literal emitted into Blood round-trips to the EXACT
# f32 bits.
# --------------------------------------------------------------------------

def f32_of(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]


def lit_f32(x):
    return repr(f32_of(x)) + "f32"


def norm3(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    assert l > 0.0
    return (v[0] / l, v[1] / l, v[2] / l)


# --------------------------------------------------------------------------
# GLB container assembly (glTF 2.0 binary format) - the gen-test-glb.py shape.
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


def pack_f32_triple(vs):
    return b"".join(struct.pack("<fff", *v) for v in vs)


def pack_f32_pair(vs):
    return b"".join(struct.pack("<ff", *v) for v in vs)


def pack_u16(vs):
    return b"".join(struct.pack("<H", v) for v in vs)


# --------------------------------------------------------------------------
# Geometry tables (hand-authored; the oracle source of truth).
#
# Each primitive is (verts, norms, uvs, tris) where tris is a list of
# (i0, i1, i2, face_normal) - the face normal is the AUTHORED expectation the
# winding assertion checks cross(b-a, c-a) against.
# --------------------------------------------------------------------------

NY = (0.0, 1.0, 0.0)
NPX = (1.0, 0.0, 0.0)
NNX = (-1.0, 0.0, 0.0)
# Ridge slope normals: the 0.8-grade slopes' outward directions
# (left slope rises toward +x from x=-5: outward = up-LEFT; right slope: up-right).
NRL = norm3((-1.2, 1.5, 0.0))
NRR = norm3((1.2, 1.5, 0.0))

QUAD_UVS = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]


def terrain_geometry():
    """Primitive 0: floor + valley walls + staircase + ridge (44 verts, 22 tris).

    Vertex layout (per-face duplication for flat normals; the ridge apex is
    DUPLICATED per slope so each slope carries its own normal):
      0..3    floor corners           (n +y)
      4..7    valley LEFT wall  x=-1.5 (n +x, toward the gutter)
      8..11   valley RIGHT wall x=+1.5 (n -x, toward the gutter)
      12..15  tread0  y=1.5 x[2,3]    (n +y)
      16..19  riser0  x=3   y[1.0,1.5](n -x, approach side)
      20..23  tread1  y=1.0 x[3,4]    (n +y)
      24..27  riser1  x=4   y[0.5,1.0](n -x)
      28..31  tread2  y=0.5 x[4,5]    (n +y)
      32..35  riser2  x=5   y[0,0.5]  (n -x)
      36..39  ridge LEFT slope  (-5,0)->(-3.5,1.2)   (n NRL)
      40..43  ridge RIGHT slope (-3.5,1.2)->(-2,0)   (n NRR)
    Quad vertex order per face: [q0, q1, q2, q3] with UVs
    (0,0),(1,0),(1,1),(0,1); the two triangles wind CCW seen from the
    playable region (the assertion below pins every one).
    """
    verts = []
    norms = []
    uvs = []
    tris = []

    def add_quad(p0, p1, p2, p3, n, t_a, t_b):
        """Add one quad (4 verts) + its two triangles (index triples into the
        quad's local 0..3) with the authored face normal."""
        base = len(verts)
        for p in (p0, p1, p2, p3):
            verts.append(p)
            norms.append(n)
        for u in QUAD_UVS:
            uvs.append(u)
        tris.append((base + t_a[0], base + t_a[1], base + t_a[2], n))
        tris.append((base + t_b[0], base + t_b[1], base + t_b[2], n))

    # Floor: y=0, x in [-6,6], z in [-4,4]. CCW-from-above split:
    # (q0,q2,q1) + (q0,q3,q2) with q0(-6,-4) q1(6,-4) q2(6,4) q3(-6,4).
    add_quad((-6.0, 0.0, -4.0), (6.0, 0.0, -4.0), (6.0, 0.0, 4.0), (-6.0, 0.0, 4.0),
             NY, (0, 2, 1), (0, 3, 2))
    # Valley LEFT wall (x=-1.5, normal +x toward the gutter):
    # q0 base z0, q1 base z1, q2 top z1, q3 top z0 -> (q0,q3,q2)+(q0,q2,q1)
    # winds +x (verified: cross((0,1,0),(0,1,3)) = +x for the (base,z0),(top,z0),(top,z1) tri).
    add_quad((-1.5, 0.0, 0.0), (-1.5, 0.0, 3.0), (-1.5, 1.0, 3.0), (-1.5, 1.0, 0.0),
             NPX, (0, 3, 2), (0, 2, 1))
    # Valley RIGHT wall (x=+1.5, normal -x toward the gutter): mirrored winding.
    add_quad((1.5, 0.0, 0.0), (1.5, 0.0, 3.0), (1.5, 1.0, 3.0), (1.5, 1.0, 0.0),
             NNX, (0, 1, 2), (0, 2, 3))
    # Staircase treads (descending +x; z in [-3,-1]): each tread quad
    # [x0,y,z0],[x1,y,z0],[x1,y,z1],[x0,y,z1] splits (q0,q2,q1)+(q0,q3,q2) -> +y.
    add_quad((2.0, 1.5, -3.0), (3.0, 1.5, -3.0), (3.0, 1.5, -1.0), (2.0, 1.5, -1.0),
             NY, (0, 2, 1), (0, 3, 2))
    add_quad((3.0, 1.0, -3.0), (4.0, 1.0, -3.0), (4.0, 1.0, -1.0), (3.0, 1.0, -1.0),
             NY, (0, 2, 1), (0, 3, 2))
    add_quad((4.0, 0.5, -3.0), (5.0, 0.5, -3.0), (5.0, 0.5, -1.0), (4.0, 0.5, -1.0),
             NY, (0, 2, 1), (0, 3, 2))
    # Risers (vertical, normal -x facing the descending approach side):
    # quad [x,ytop,z0],[x,ybot,z0],[x,ybot,z1],[x,ytop,z1] splits
    # (q0,q1,q2)+(q0,q2,q3) -> -x (verified: cross((0,-0.5,0),(0,-0.5,2)) = -x).
    add_quad((3.0, 1.5, -3.0), (3.0, 1.0, -3.0), (3.0, 1.0, -1.0), (3.0, 1.5, -1.0),
             NNX, (0, 1, 2), (0, 2, 3))
    add_quad((4.0, 1.0, -3.0), (4.0, 0.5, -3.0), (4.0, 0.5, -1.0), (4.0, 1.0, -1.0),
             NNX, (0, 1, 2), (0, 2, 3))
    add_quad((5.0, 0.5, -3.0), (5.0, 0.0, -3.0), (5.0, 0.0, -1.0), (5.0, 0.5, -1.0),
             NNX, (0, 1, 2), (0, 2, 3))
    # Ridge LEFT slope: (-5,0,z) -> (-3.5,1.2,z), z in [-3,-1]. Quad
    # [Lb z0, Lb2 z1, Rt2 z1, Rt z0] splits (q0,q2,q3)+(q0,q1,q2) -> up-left
    # (the rt2_ridge pattern verbatim: (Lb,Rt2,Rt) + (Lb,Lb2,Rt2)).
    add_quad((-5.0, 0.0, -3.0), (-5.0, 0.0, -1.0), (-3.5, 1.2, -1.0), (-3.5, 1.2, -3.0),
             NRL, (0, 2, 3), (0, 1, 2))
    # Ridge RIGHT slope: (-3.5,1.2,z) -> (-2,0,z). Quad [Rt z0, Rt2 z1, Rb2 z1, Rb z0]
    # splits (q0,q2,q3)+(q0,q1,q2) -> up-right (the rt2_ridge pattern:
    # (Rt,Rb2,Rb) + (Rt,Rt2,Rb2)).
    add_quad((-3.5, 1.2, -3.0), (-3.5, 1.2, -1.0), (-2.0, 0.0, -1.0), (-2.0, 0.0, -3.0),
             NRR, (0, 2, 3), (0, 1, 2))
    return verts, norms, uvs, tris


def catchment_geometry():
    """Primitive 1: the catchment strip y=0, x in [6,40], z in [-4,4] (+y)."""
    verts = []
    norms = []
    uvs = []
    tris = []
    base = 0
    for p in ((6.0, 0.0, -4.0), (40.0, 0.0, -4.0), (40.0, 0.0, 4.0), (6.0, 0.0, 4.0)):
        verts.append(p)
        norms.append(NY)
    for u in QUAD_UVS:
        uvs.append(u)
    tris.append((base + 0, base + 2, base + 1, NY))
    tris.append((base + 0, base + 3, base + 2, NY))
    return verts, norms, uvs, tris


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def assert_winding(name, verts, tris):
    """THE WINDING CONTRACT: every triangle's computed normal
    cross(b-a, c-a) must agree with the authored face normal (dot > 0.99 after
    normalization). A fixture edit that inverts a face fires HERE, never
    silently in the demo (the kind-20/21/22 kernels would SILENTLY miss
    contacts on an inverted face - the documented graceful degradation)."""
    for k, (i0, i1, i2, n) in enumerate(tris):
        cn = norm3(cross(sub(verts[i1], verts[i0]), sub(verts[i2], verts[i0])))
        d = dot(cn, norm3(n))
        assert d > 0.99, "%s tri %d winding inverted: dot=%.6f" % (name, k, d)
    print("%s: %d triangles, winding contract verified (all dots > 0.99)" % (name, len(tris)))


def prim_payload(verts, norms, uvs, tris):
    """Pack one primitive's attribute streams + indices; return (bin, accessors,
    bufferViews) with explicit byte offsets (the gen-test-glb.py mesh_payload
    shape; indices u16 componentType 5123)."""
    idx = []
    for (i0, i1, i2, _n) in tris:
        idx += [i0, i1, i2]
    pos_b = pack_f32_triple(verts)
    nrm_b = pack_f32_triple(norms)
    uv_b = pack_f32_pair(uvs)
    idx_b = pack_u16(idx)
    o1 = len(pos_b)
    o2 = o1 + len(nrm_b)
    o3 = o2 + len(uv_b)
    bin_data = pos_b + nrm_b + uv_b + idx_b
    accs = [
        {"componentType": 5126, "count": len(verts), "type": "VEC3"},
        {"componentType": 5126, "count": len(verts), "type": "VEC3"},
        {"componentType": 5126, "count": len(verts), "type": "VEC2"},
        {"componentType": 5123, "count": len(idx), "type": "SCALAR"},
    ]
    # "buffer": 0 is REQUIRED by the engine importer (gt_i64f default -1 ->
    # GLTF_E_FIELD on absence; the glTF 2.0 spec makes it optional-with-
    # default-0, but the importer's curated-payload discipline refuses an
    # ambiguous buffer ref - gen-test-glb.py always emits it too).
    bvs = [
        {"buffer": 0, "byteOffset": 0, "byteLength": len(pos_b)},
        {"buffer": 0, "byteOffset": o1, "byteLength": len(nrm_b)},
        {"buffer": 0, "byteOffset": o2, "byteLength": len(uv_b)},
        {"buffer": 0, "byteOffset": o3, "byteLength": len(idx_b)},
    ]
    return bin_data, accs, bvs


def build_glb():
    tv, tn, tu, tt = terrain_geometry()
    cv, cn, cu, ct = catchment_geometry()
    assert_winding("terrain", tv, tt)
    assert_winding("catchment", cv, ct)
    # Caps: the Mesh record ceilings the trimesh seam mirrors (fail-closed
    # downstream at TRIMESH_MAX_VERTS=256 / TRIMESH_MAX_TRIS=85).
    assert len(tv) <= 256 and len(tt) <= 85 and len(cv) <= 256 and len(ct) <= 85

    bin0, acc0, bv0 = prim_payload(tv, tn, tu, tt)
    bin1, acc1, bv1 = prim_payload(cv, cn, cu, ct)
    shift = len(bin0)
    for bv in bv1:
        bv["byteOffset"] += shift
    bin_data = bin0 + bin1
    accs = acc0 + acc1
    bvs = bv0 + bv1
    # Accessor -> bufferView refs: prim 0's four accessors read views 0..3,
    # prim 1's read views 4..7 (the shifted offsets above).
    for i in range(4):
        accs[i]["bufferView"] = i
        accs[4 + i]["bufferView"] = 4 + i

    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-trimesh-demo-glb"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "LevelNode", "mesh": 0}],
        "meshes": [{
            "name": "TerrainMesh",
            "primitives": [
                {"mode": 4, "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3},
                {"mode": 4, "attributes": {"POSITION": 4, "NORMAL": 5, "TEXCOORD_0": 6}, "indices": 7},
            ],
        }],
        "accessors": accs,
        "bufferViews": bvs,
        "buffers": [{"byteLength": len(bin_data)}],
    }
    # Fix accessor bufferView refs explicitly (prim 0 -> views 0..3, prim 1 -> 4..7).
    for i in range(4):
        accs[i]["bufferView"] = i
        accs[4 + i]["bufferView"] = 4 + i
    return glb_pack(jobj, bin_data), tv, tt, cv, ct


# --------------------------------------------------------------------------
# Oracle tables: the demo's element-wise vertex-search witnesses pin these
# EXACT world positions in the imported meshes (identity node transform =>
# world == local). Emitted as exact-round-trip f32 literals.
# --------------------------------------------------------------------------

ORACLE_VERTS = [
    ("APEX", 0, (-3.5, 1.2, -3.0)),    # ridge apex (left-slope copy)
    ("TREAD1", 0, (4.0, 1.0, -1.0)),   # tread1 far corner
    ("WALLTOP", 0, (-1.5, 1.0, 3.0)),  # valley left-wall top
    ("FLOORC", 0, (-6.0, 0.0, -4.0)),  # floor corner
    ("RISER2T", 0, (5.0, 0.5, -3.0)),  # riser2 top / tread2 corner
    ("RISER0B", 0, (3.0, 1.0, -3.0)),  # riser0 bottom / tread1 near corner
    ("CATCHC", 1, (40.0, 0.0, 4.0)),   # catchment far corner (primitive 1)
]


def emit_blood(path, glb, tv, tt, cv, ct):
    lines = []
    lines.append("// --------------------------------------------------------------------")
    lines.append("// GENERATED FILE - DO NOT EDIT BY HAND.")
    lines.append("// Regenerate (repo root):  python3 scripts/gen-trimesh-demo-glb.py")
    lines.append("//")
    lines.append("// The trimesh-demo level fixture's GLB bytes, embedded so")
    lines.append("// experiments/trimesh-demo stays pure (no filesystem) and wasip1-")
    lines.append("// capable. One GLB, TWO primitives (one mesh record pair -> TWO")
    lines.append("// GltfMeshRec records -> TWO trimesh statics through the importer")
    lines.append("// auto-wiring seam). Oracle constants below are the generator's")
    lines.append("// INDEPENDENT expectations (the gen-test-glb.py discipline: never")
    lines.append("// output of the Blood importer). Winding contract: every face winds")
    lines.append("// CCW-from-the-playable-region (the generator asserts it per")
    lines.append("// triangle - see scripts/gen-trimesh-demo-glb.py).")
    lines.append("// --------------------------------------------------------------------")
    lines.append("")
    lines.append("namespace trimesh.demo")
    lines.append("")
    lines.append("pub const TMD_SCENE_GLB: [u8; %d] = [" % len(glb))
    for i in range(0, len(glb), 16):
        chunk = glb[i:i + 16]
        rows = ", ".join("0x%02X" % b for b in chunk)
        sep = "," if i + 16 < len(glb) else ""
        lines.append("    " + rows + sep)
    lines.append("]")
    lines.append("")
    lines.append("/// Primitive 0 (TerrainMesh): the level proper.")
    lines.append("pub const TMD_VERT_N: u64 = %du64" % len(tv))
    lines.append("pub const TMD_IDX_N: u64 = %du64" % (3 * len(tt)))
    lines.append("pub const TMD_TRI_N: u64 = %du64" % len(tt))
    lines.append("/// Primitive 1 (CatchMesh): the capsule ride-out strip.")
    lines.append("pub const TMD2_VERT_N: u64 = %du64" % len(cv))
    lines.append("pub const TMD2_IDX_N: u64 = %du64" % (3 * len(ct)))
    lines.append("pub const TMD2_TRI_N: u64 = %du64" % len(ct))
    lines.append("/// Import shape: one node, two mesh records (one per primitive).")
    lines.append("pub const TMD_NODE_N: u64 = 1u64")
    lines.append("pub const TMD_REC_N: u64 = 2u64")
    lines.append("")
    lines.append("/// Oracle vertex positions (exact f32 literals; the demo searches")
    lines.append("/// the IMPORTED world meshes for these element-wise). Tuple:")
    lines.append("/// (primitive index, x, y, z).")
    for (name, prim, p) in ORACLE_VERTS:
        lines.append("pub const TMD_ORACLE_%s: [f32; 4] = [%df32, %s, %s, %s]" % (
            name, prim, lit_f32(p[0]), lit_f32(p[1]), lit_f32(p[2])))
    lines.append("")
    with open(path, "w") as f:
        f.write("\n".join(lines))
    print("wrote %s (%d GLB bytes, %d source lines)" % (path, len(glb), len(lines)))


def main():
    glb, tv, tt, cv, ct = build_glb()
    # Round-trip sanity: unpack and re-verify the winding contract on the
    # UNPACKED position accessor (the bytes that actually ship).
    assert glb[:4] == MAGIC
    version, total = struct.unpack("<II", glb[4:12])
    assert version == 2 and total == len(glb)
    at = 12
    jlen, jtype = struct.unpack("<II", glb[at:at + 8])
    at += 8
    jobj = json.loads(glb[at:at + jlen].decode("utf-8").strip())
    at += jlen
    blen, btype = struct.unpack("<II", glb[at:at + 8])
    at += 8
    bin_data = glb[at:at + blen]
    # Decode primitive 0's POSITION accessor from the shipped bytes.
    a0 = jobj["accessors"][0]
    bv0 = jobj["bufferViews"][a0["bufferView"]]
    off = bv0["byteOffset"]
    n = a0["count"]
    pos0 = [struct.unpack("<fff", bin_data[off + 12 * i: off + 12 * i + 12]) for i in range(n)]
    assert len(pos0) == len(tv)
    for i in range(n):
        for k in range(3):
            assert abs(pos0[i][k] - f32_of(tv[i][k])) < 1e-9, "pos roundtrip drift vert %d" % i
    print("round-trip: %d GLB bytes, primitive 0 positions decode exact" % len(glb))
    emit_blood(OUT, glb, tv, tt, cv, ct)


if __name__ == "__main__":
    main()
