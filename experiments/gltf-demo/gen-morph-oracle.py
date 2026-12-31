#!/usr/bin/env python3
"""Oracle generator for the glTF morph-target arc (Arc A deepening part 3).

STALENESS WARNING (R150 integration, lead): THIS GENERATOR IS OUT OF SYNC with
runtime/gltf_morph_test_data.blood as of Arc A part 26 (morph TANGENT deltas).
The runtime file was regenerated with: MRC's morph TANGENT fixed to a real VEC4
FLOAT delta (was VEC3 NORMAL - legal only under the old ignore path that never
read/validated it), plus the new MRT asset (tangent-delta blend oracles, handedness
rides verbatim). Running THIS script would CLOBBER those part-26 changes and break
the MRT tests. The runtime file is currently SOURCE-OF-TRUTH; its provenance header
documents the lineage. Do NOT run this generator until it is ported to the part-26
logic (the part-26 generator lived in ephemeral /tmp - see the runtime file's
carry-over note). The demo-side output (glb_morph_data.blood) is UNAFFECTED by
part 26 (the morph-tangent blend is CPU-side; GPU/demo layouts unchanged).

Emits TWO files:
  runtime/gltf_morph_test_data.blood     - unit-test assets + oracle constants
                                           (namespace niubee.runtime)
  experiments/gltf-demo/glb_morph_data.blood - demo asset + demo constants
                                           (namespace gltf.demo)

Assets (all built on ONE flat-shaded 24-vertex unit cube, positions +-0.5,
per-face axis unit normals, per-face UVs; triangle winding self-checked at
generation time against the face normals - CCW-from-outside):
  MOR "morph"  - two morph targets on the cube:
                   T0 "spire": POSITION delta lifts the twelve y=+0.5 verts
                     by (0,+1,0); NO NORMAL key (zero delta stream - witnesses
                     the position-only path that keeps base normals bit-exact).
                   T1 "tilt":  POSITION delta shifts those verts by (+1,0,0);
                     NORMAL delta (0.5,0,0) on the four TOP-face verts only
                     (witnesses normal renormalization: normalize((0,1,0) +
                     w*(0.5,0,0)) is non-dyadic at every w > 0).
                 node.weights [0.25, 0.75] OVERRIDES mesh.weights [0.5, 0.5]
                 (precedence witness); one weights-channel animation (LINEAR
                 FLOAT VEC2, keys (0,0) -> (1,1) over t in [0,1]).
  MRB "byte"   - same geometry/targets; weights animation output is a
                 NORMALIZED BYTE VEC2 (keys (0,0) -> (127,127): decoded
                 (0,0) -> (1,1) exactly - witnesses the integer weight-stream
                 decode path); mesh.weights [1.0, 0.0] with NO node.weights
                 (mesh-link fallback witness); no animation degeneracy.
  MRC "zeros"  - same geometry/targets; NO weights arrays anywhere (zeros
                 default witness: the static pose passes the base mesh through
                 bit-exactly); T0 carries a TANGENT delta key (recognized-but-
                 unapplied: one GLTF_R_ATTR_IGNORED report, delta never read).

Oracle method: the blend kernel mirror (morph_vert: identity fast path, fixed
target-order per-component accumulation acc = acc + w_j * d_j, zero-delta
fast paths, v3_norm renormalization) and the mesh_transform mirror (position
affine + linear-part normal renormalize) are reimplemented here with numpy
float32 scalars, which round identically to Blood's f32 ops (verified for
a*b+c patterns in the skin arc: no FMA contraction). Pinned expectations are
emitted via lit_f32 (pack->unpack->repr), the same byte-copy-fidelity pattern
as gen-test-glb.py / gen-skin-oracle.py. Expected streams carry the chunker's
triangle-first-appearance permutation (the chunker reorders vertices by
reference order, exactly like the skin oracle).

Regenerate (repo root):
  <bundled python> experiments/gltf-demo/gen-morph-oracle.py
"""
import json
import math
import os
import struct

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT_RUNTIME = os.path.join(ROOT, "runtime", "gltf_morph_test_data.blood")
OUT_DEMO = os.path.join(ROOT, "experiments", "gltf-demo", "glb_morph_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A  # 'JSON'
CHUNK_BIN = 0x004E4942   # 'BIN\0'

# Error codes mirror runtime/gltf_import.blood's GLTF_E_* constants.
E_FIELD = 6
E_ANIMATION = 29
E_MORPH = 30


# --------------------------------------------------------------------------
# f32 helpers (lit_f32 pattern: exact bit round-trip).
# --------------------------------------------------------------------------

def f32_of(x):
    return struct.unpack("<f", struct.pack("<f", float(x)))[0]


def lit_f32(x):
    """Blood f32 literal string that round-trips to the exact f32 bits."""
    return repr(f32_of(x)) + "f32"


def F(x):
    """numpy float32 scalar (IEEE binary32, same rounding as Blood f32)."""
    return np.float32(x)


# --------------------------------------------------------------------------
# Kernel mirrors - EXACT expression trees from the Blood implementation
# (runtime/math3d.blood, runtime/mesh3d.blood, runtime/gltf_import.blood).
# Vec3 = tuple of np.float32. Mat4 = list of 16 np.float32 (column-major).
# --------------------------------------------------------------------------

def v3_norm(v):
    # Blood v3_norm: l = sqrt(dot(v,v)) LEFT-associative; if l <= 0 -> zero;
    # else v * (1/l) (reciprocal MULTIPLY - mirrors math3d exactly).
    d = F(F(v[0] * v[0] + F(v[1] * v[1])) + v[2] * v[2])
    l = F(math.sqrt(float(d)))
    if l <= F(0):
        return (F(0), F(0), F(0))
    inv = F(F(1) / l)
    return (F(v[0] * inv), F(v[1] * inv), F(v[2] * inv))


def mat4_xform_affine(m, p):
    # Blood mat4_xform_affine - chained-add order mirrored.
    x = F(F(F(F(m[0] * p[0]) + F(m[4] * p[1])) + F(m[8] * p[2])) + m[12])
    y = F(F(F(F(m[1] * p[0]) + F(m[5] * p[1])) + F(m[9] * p[2])) + m[13])
    z = F(F(F(F(m[2] * p[0]) + F(m[6] * p[1])) + F(m[10] * p[2])) + m[14])
    return (x, y, z)


def mesh_transform_vert(m, pos, nrm):
    # Blood mesh_transform per-vertex path: affine position + LINEAR-part
    # normal renormalize (the world-space entry applies this; the MOR node is
    # identity, so the mirror exercises the exact identity expression tree).
    p = mat4_xform_affine(m, pos)
    nr = (F(F(F(m[0] * nrm[0]) + F(m[4] * nrm[1])) + F(m[8] * nrm[2])),
          F(F(F(m[1] * nrm[0]) + F(m[5] * nrm[1])) + F(m[9] * nrm[2])),
          F(F(F(m[2] * nrm[0]) + F(m[6] * nrm[1])) + F(m[10] * nrm[2])))
    return p, v3_norm(nr)


IDENTITY = [F(1), F(0), F(0), F(0), F(0), F(1), F(0), F(0),
            F(0), F(0), F(1), F(0), F(0), F(0), F(0), F(1)]


def morph_vert(bp, bn, dps, dns, w):
    # Blood gt_morph_local per-vertex path (the morph arc kernel):
    # - identity fast path: ALL weights exactly zero -> base vertex verbatim;
    # - positional/normal delta accumulation: fixed target order, per-
    #   component acc = acc + w_j * d_j (each product rounded, then added);
    # - zero-delta-sum fast paths keep the base components BIT-EXACT;
    # - normals renormalize ONLY when their blended delta is nonzero.
    fz = True
    for wj in w:
        if wj != F(0):
            fz = False
    if fz:
        return bp, bn
    dpx = F(0)
    dpy = F(0)
    dpz = F(0)
    for j in range(len(w)):
        d = dps[j]
        wj = w[j]
        dpx = F(dpx + F(wj * d[0]))
        dpy = F(dpy + F(wj * d[1]))
        dpz = F(dpz + F(wj * d[2]))
    dnx = F(0)
    dny = F(0)
    dnz = F(0)
    for j in range(len(w)):
        d = dns[j]
        wj = w[j]
        dnx = F(dnx + F(wj * d[0]))
        dny = F(dny + F(wj * d[1]))
        dnz = F(dnz + F(wj * d[2]))
    if dpx == F(0) and dpy == F(0) and dpz == F(0):
        np_ = bp
    else:
        np_ = (F(bp[0] + dpx), F(bp[1] + dpy), F(bp[2] + dpz))
    if dnx == F(0) and dny == F(0) and dnz == F(0):
        nn = bn
    else:
        nn = v3_norm((F(bn[0] + dnx), F(bn[1] + dny), F(bn[2] + dnz)))
    return np_, nn


def samp_weights_lin(t0, t1, v0, v1, t):
    # Blood gltf_samp_sample_weights LINEAR mirror: bracket [t0,t1], u =
    # (t - t0)/(t1 - t0), per component a + (b - a) * u. Pinned times are
    # exact-key or dyadic-u, so every result is bit-exact here too.
    u = F((t - t0) / (t1 - t0))
    return tuple(F(v0[i] + F((v1[i] - v0[i]) * u)) for i in range(len(v0)))


# --------------------------------------------------------------------------
# GLB container assembly (glb_pack precedent from gen-test-glb.py).
# --------------------------------------------------------------------------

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


def pack_f32_stream(vals):
    return b"".join(struct.pack("<f", float(v)) for v in vals)


def pack_f32_triples(vs):
    return b"".join(struct.pack("<fff", *[float(c) for c in v]) for v in vs)


def pack_f32_pairs(vs):
    return b"".join(struct.pack("<ff", *[float(c) for c in v]) for v in vs)


def pack_u16_stream(vs):
    return b"".join(struct.pack("<H", v) for v in vs)


def pack_i8_stream(vs):
    return b"".join(struct.pack("<b", v) for v in vs)


# --------------------------------------------------------------------------
# The cube (flat-shaded, 24 verts) + morph delta tables.
# --------------------------------------------------------------------------
# Faces listed CCW-from-outside (right-handed, +Y up - the engine/glTF shared
# convention). Each face: 4 corners + outward normal; triangles (0,1,2),(0,2,3).
# The generation-time self-check below verifies EVERY triangle's geometric
# normal (cross product) against the declared face normal - a winding mistake
# aborts the generator instead of shipping a wrong-bits asset.

CUBE_FACES = [
    # +X
    ([(0.5, -0.5, -0.5), (0.5, 0.5, -0.5), (0.5, 0.5, 0.5), (0.5, -0.5, 0.5)], (1.0, 0.0, 0.0)),
    # -X
    ([(-0.5, -0.5, -0.5), (-0.5, -0.5, 0.5), (-0.5, 0.5, 0.5), (-0.5, 0.5, -0.5)], (-1.0, 0.0, 0.0)),
    # +Y
    ([(-0.5, 0.5, -0.5), (-0.5, 0.5, 0.5), (0.5, 0.5, 0.5), (0.5, 0.5, -0.5)], (0.0, 1.0, 0.0)),
    # -Y
    ([(-0.5, -0.5, -0.5), (0.5, -0.5, -0.5), (0.5, -0.5, 0.5), (-0.5, -0.5, 0.5)], (0.0, -1.0, 0.0)),
    # +Z
    ([(-0.5, -0.5, 0.5), (0.5, -0.5, 0.5), (0.5, 0.5, 0.5), (-0.5, 0.5, 0.5)], (0.0, 0.0, 1.0)),
    # -Z
    ([(-0.5, -0.5, -0.5), (-0.5, 0.5, -0.5), (0.5, 0.5, -0.5), (0.5, -0.5, -0.5)], (0.0, 0.0, -1.0)),
]

CUBE_POS = []
CUBE_NRM = []
CUBE_UV = []
CUBE_IDX = []
for _fc in CUBE_FACES:
    _corners, _n = _fc
    _base = len(CUBE_POS)
    for _c in _corners:
        CUBE_POS.append(_c)
        CUBE_NRM.append(_n)
    # Per-face UVs: corner order (0,0),(1,0),(1,1),(0,1).
    CUBE_UV.extend([(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)])
    CUBE_IDX.extend([_base + 0, _base + 1, _base + 2, _base + 0, _base + 2, _base + 3])

VERT_N = len(CUBE_POS)  # 24
assert VERT_N == 24


def check_winding():
    """Every triangle's geometric normal must match its face normal (CCW
    from outside). Aborts on any mismatch."""
    for fi in range(6):
        n = CUBE_FACES[fi][1]
        for tri in (0, 3):
            a = CUBE_POS[CUBE_IDX[fi * 6 + tri]]
            b = CUBE_POS[CUBE_IDX[fi * 6 + tri + 1]]
            c = CUBE_POS[CUBE_IDX[fi * 6 + tri + 2]]
            e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
            e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
            cr = (e1[1] * e2[2] - e1[2] * e2[1],
                  e1[2] * e2[0] - e1[0] * e2[2],
                  e1[0] * e2[1] - e1[1] * e2[0])
            dot = cr[0] * n[0] + cr[1] * n[1] + cr[2] * n[2]
            assert dot > 0.0, "face %d triangle %d winds inward" % (fi, tri)


check_winding()

# Upper verts (y == +0.5): 12 of the 24 (four +Y face, two per side face,
# two on +/-Z faces). Verified at generation time.
UPPER = [i for i in range(VERT_N) if CUBE_POS[i][1] == 0.5]
assert len(UPPER) == 12
# Top-face verts (+Y face, indices 8..11) get the T1 NORMAL delta.
TOPFACE = [8, 9, 10, 11]
assert all(CUBE_NRM[i] == (0.0, 1.0, 0.0) for i in TOPFACE)

# T0 "spire": lift the upper verts by (0,+1,0). No NORMAL key (zero stream).
T0_DELTA = [(0.0, 1.0, 0.0) if i in UPPER else (0.0, 0.0, 0.0) for i in range(VERT_N)]
# T1 "tilt": shift the upper verts by (+1,0,0); NORMAL delta (0.5,0,0) on the
# four top-face verts only (renormalization witness).
T1_DELTA = [(1.0, 0.0, 0.0) if i in UPPER else (0.0, 0.0, 0.0) for i in range(VERT_N)]
T1N_DELTA = [(0.5, 0.0, 0.0) if i in TOPFACE else (0.0, 0.0, 0.0) for i in range(VERT_N)]


# --------------------------------------------------------------------------
# Scene builder.
# --------------------------------------------------------------------------
# Accessor layout (fixed):
#   0 POSITION (VEC3 f32)   1 NORMAL (VEC3 f32)     2 TEXCOORD_0 (VEC2 f32)
#   3 indices (SCALAR u16)  4 T0 POSITION delta     5 T1 POSITION delta
#   6 T1 NORMAL delta       7 anim times (SCALAR)   8 anim weights output
# bufferViews follow the chunk order 1:1.

def morph_scene(anim_byte=False, node_weights=None, mesh_weights=None, tangent=False):
    """Build (jobj, chunks). chunks[i] is bufferView i's raw bytes."""
    pos_c = pack_f32_triples(CUBE_POS)
    nrm_c = pack_f32_triples(CUBE_NRM)
    uv_c = pack_f32_pairs(CUBE_UV)
    idx_c = pack_u16_stream(CUBE_IDX)
    t0_c = pack_f32_triples(T0_DELTA)
    t1_c = pack_f32_triples(T1_DELTA)
    t1n_c = pack_f32_triples(T1N_DELTA)
    tim_c = pack_f32_stream([0.0, 1.0])
    if anim_byte:
        # Normalized signed-byte weights: (0,0) -> (127,127) decodes to
        # (0,0) -> (1,1) exactly (127/127 == 1.0 in f32).
        wgt_c = pack_i8_stream([0, 0, 127, 127])
        wout_acc = {"bufferView": 8, "componentType": 5120, "count": 2, "type": "VEC2", "normalized": True}
    else:
        wgt_c = pack_f32_stream([0.0, 0.0, 1.0, 1.0])
        wout_acc = {"bufferView": 8, "componentType": 5126, "count": 2, "type": "VEC2"}
    chunks = [pos_c, nrm_c, uv_c, idx_c, t0_c, t1_c, t1n_c, tim_c, wgt_c]
    off = 0
    bvs = []
    for c in chunks:
        bvs.append({"buffer": 0, "byteOffset": off, "byteLength": len(c)})
        off += len(c)
    t0_entry = {"POSITION": 4}
    if tangent:
        # TANGENT delta: recognized-but-unapplied (points at the base NORMAL
        # accessor - never read; the ignore path validates nothing).
        t0_entry["TANGENT"] = 1
    prim = {
        "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
        "indices": 3,
        "mode": 4,
        "material": 0,
        "targets": [t0_entry, {"POSITION": 5, "NORMAL": 6}],
    }
    mesh = {"primitives": [prim]}
    if mesh_weights is not None:
        mesh["weights"] = list(mesh_weights)
    node = {"name": "MorphRoot", "mesh": 0}
    if node_weights is not None:
        node["weights"] = list(node_weights)
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-morph-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [node],
        "meshes": [mesh],
        "materials": [{
            "name": "MorphMat",
            "pbrMetallicRoughness": {"baseColorFactor": [0.3, 0.7, 1.0, 1.0],
                                     "metallicFactor": 0.0, "roughnessFactor": 0.6},
        }],
        "animations": [{
            "name": "MorphCycle",
            "samplers": [{"input": 7, "output": 8, "interpolation": "LINEAR"}],
            "channels": [{"sampler": 0, "target": {"node": 0, "path": "weights"}}],
        }],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": VERT_N, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5123, "count": len(CUBE_IDX), "type": "SCALAR"},
            {"bufferView": 4, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 5, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 6, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 7, "componentType": 5126, "count": 2, "type": "SCALAR"},
            wout_acc,
        ],
        "buffers": [{"byteLength": off}],
        "bufferViews": bvs,
    }
    return jobj, chunks


def pack_scene(jobj, chunks):
    return glb_pack(jobj, b"".join(chunks))


# --------------------------------------------------------------------------
# Oracle computation.
# --------------------------------------------------------------------------

def f32_tuple(t):
    return (F(t[0]), F(t[1]), F(t[2]))


def morph_oracle(weights_list):
    """World-space (identity node) morphed pos/nrm streams for each pinned
    weight set, in POSITION-table order (the caller permutes for the chunker).
    Mirrors: gt_morph_local -> mesh_transform(identity)."""
    out = []
    for wl in weights_list:
        w = [F(x) for x in wl]
        ps = []
        ns = []
        for i in range(VERT_N):
            bp = f32_tuple(CUBE_POS[i])
            bn = f32_tuple(CUBE_NRM[i])
            # Per-vertex delta PAIR (the kernel indexes dps/dns by target):
            # positions T0 then T1; normals: T0 has NO NORMAL key (zero
            # stream - the importer pads it), T1 carries its per-vertex
            # normal delta.
            dps = [f32_tuple(T0_DELTA[i]), f32_tuple(T1_DELTA[i])]
            dns = [(F(0), F(0), F(0)), f32_tuple(T1N_DELTA[i])]
            mp, mn = morph_vert(bp, bn, dps, dns, w)
            wp_, wn = mesh_transform_vert(IDENTITY, mp, mn)
            ps.append(wp_)
            ns.append(wn)
        out.append((ps, ns))
    return out


def first_appearance_perm(idx):
    """The chunker emits vertices in triangle-first-appearance order, NOT
    POSITION order - expected streams must be permuted to match."""
    seen = []
    for i in idx:
        if i not in seen:
            seen.append(i)
    return seen


def perm_stream(vals, stride, perm):
    """Reorder a flat stream (stride components per vertex) by the chunk
    permutation (output slot k <- global vertex perm[k])."""
    out = []
    for g in perm:
        for c in range(stride):
            out.append(vals[g * stride + c])
    return out


def flatten_pos(ps):
    out = []
    for p in ps:
        out.extend([p[0], p[1], p[2]])
    return out


# --------------------------------------------------------------------------
# Rejection battery mutations (fail-closed codes).
# --------------------------------------------------------------------------

def build_rejections():
    cases = []  # (name, code, bytes)

    def add(name, code, jobj_mut, chunk_mut=None):
        jobj, chunks = morph_scene(node_weights=[0.25, 0.75], mesh_weights=[0.5, 0.5])
        jobj_mut(jobj)
        if chunk_mut is not None:
            chunk_mut(chunks)
        cases.append((name, code, pack_scene(jobj, chunks)))

    # --- container-type errors stay GLTF_E_FIELD (house rule) ---
    add("mrr_targets_not_array", E_FIELD,
        lambda j: j["meshes"][0]["primitives"][0].__setitem__("targets", 5))
    add("mrr_target_not_object", E_FIELD,
        lambda j: j["meshes"][0]["primitives"][0]["targets"].__setitem__(0, 5))
    # --- morph domain (GLTF_E_MORPH = 30) ---
    add("mrr_delta_accessor_oor", E_MORPH,
        lambda j: j["meshes"][0]["primitives"][0]["targets"][0].__setitem__("POSITION", 99))
    add("mrr_delta_bad_dim", E_MORPH,
        lambda j: j["accessors"][4].__setitem__("type", "VEC2"))
    add("mrr_delta_count", E_MORPH,
        lambda j: j["accessors"][4].__setitem__("count", 5))
    def _mw_len(j):
        j["nodes"][0].pop("weights", None)
        j["meshes"][0].__setitem__("weights", [0.5])
    add("mrr_mesh_weights_len", E_MORPH, _mw_len)
    # Weights ELEMENT type error (string where a number is required): the
    # adapter refuses GLTF_E_FIELD. NOTE on NON-FINITE weights: they are
    # UNREACHABLE through this toolchain's JSON layer - bare NaN/Infinity
    # tokens fail at document parse (E_JSON) and an overflowing literal
    # (1e400) fails as_f64 (E_FIELD) before the importer's finiteness gate
    # (GLTF_E_MORPH class) can run; the gate stays as defense-in-depth for
    # future input paths. Measured, not assumed: both probes ran against
    # blood 0.0.28.
    add("mrr_node_weights_bad_elem", E_FIELD,
        lambda j: j["nodes"][0].__setitem__("weights", ["oops", 0.0]))
    add("mrr_target_cap", E_MORPH,
        lambda j: j["meshes"][0]["primitives"][0]["targets"].extend([{} for _ in range(63)]))
    # --- animation domain (GLTF_E_ANIMATION = 29) ---
    add("mrr_weights_chan_no_targets", E_ANIMATION,
        lambda j: j["meshes"][0]["primitives"][0].pop("targets"))
    add("mrr_weights_chan_dim", E_ANIMATION,
        lambda j: j["accessors"][8].__setitem__("type", "VEC3"))
    def _meshless(j):
        j["nodes"].append({"name": "Empty"})
        j["scenes"][0].__setitem__("nodes", [0, 1])
        j["animations"][0]["channels"][0]["target"].__setitem__("node", 1)
    add("mrr_weights_chan_meshless", E_ANIMATION, _meshless)

    return cases


# --------------------------------------------------------------------------
# Blood emission helpers.
# --------------------------------------------------------------------------

def emit_bytes(name, data, per_line=20, indent="    "):
    lines = ["pub const %s: [u8; %d] = [" % (name, len(data))]
    line = []
    for b in data:
        line.append("0x%02X" % b)
        if len(line) == per_line:
            lines.append(indent + ", ".join(line) + ",")
            line = []
    if line:
        lines.append(indent + ", ".join(line) + ",")
    lines.append("]")
    return "\n".join(lines)


def emit_f32(name, vals, per_line=8, indent="    "):
    lines = ["pub const %s: [f32; %d] = [" % (name, len(vals))]
    for i in range(0, len(vals), per_line):
        chunk = vals[i:i + per_line]
        lines.append(indent + ", ".join(lit_f32(v) for v in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


def emit_u64(name, vals, per_line=12, indent="    "):
    lines = ["pub const %s: [u64; %d] = [" % (name, len(vals))]
    for i in range(0, len(vals), per_line):
        chunk = vals[i:i + per_line]
        lines.append(indent + ", ".join("%du64" % v for v in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


# --------------------------------------------------------------------------
# Main.
# --------------------------------------------------------------------------

def main():
    rejections = build_rejections()
    perm = first_appearance_perm(CUBE_IDX)
    assert len(perm) == VERT_N

    # Pinned weight sets (labels used in constant names):
    #   ID (0,0) identity fast path; S (1,0) spire; T (0,1) tilt;
    #   MID (0.5,0.5) dyadic blend; NON (0.3,0.6) non-dyadic blend;
    #   FULL (1,1) demo endpoint.
    wsets = [("ID", (0.0, 0.0)), ("S", (1.0, 0.0)), ("T", (0.0, 1.0)),
             ("MID", (0.5, 0.5)), ("NON", (0.3, 0.6)), ("FULL", (1.0, 1.0))]
    oracle = morph_oracle([wl for _, wl in wsets])
    for (label, _), (ps, ns) in zip(wsets, oracle):
        # Sanity: the identity set must come out BIT-EXACT vs the packed base
        # (fast path); a mismatch means the mirror drifted from the kernel.
        if label == "ID":
            for i in range(VERT_N):
                for k in range(3):
                    assert float(ps[i][k]) == f32_of(CUBE_POS[i][k]), \
                        "identity fast path broke at vert %d comp %d" % (i, k)
                    assert float(ns[i][k]) == f32_of(CUBE_NRM[i][k]), \
                        "identity normal broke at vert %d comp %d" % (i, k)
    # Hand-derived spot checks (the identity fast path CANNOT see delta-table
    # or per-vertex-index bugs - these catch them at generation time):
    # S=(1,0): upper verts lift by exactly +1 in Y (dyadic); lower verts keep
    # their base positions bit-exactly (zero positional delta sum).
    s_ps = oracle[1][0]
    for i in range(VERT_N):
        if i in UPPER:
            assert float(s_ps[i][1]) == f32_of(CUBE_POS[i][1] + 1.0), "spire lift broke at %d" % i
            assert float(s_ps[i][0]) == f32_of(CUBE_POS[i][0]), "spire x drift at %d" % i
        else:
            for k in range(3):
                assert float(s_ps[i][k]) == f32_of(CUBE_POS[i][k]), "spire touched lower vert %d" % i
    # T=(0,1): upper verts shift +1 in X; top-face normals renormalize to
    # normalize((0.5,1,0)) (non-dyadic - the mirror pins it); other normals
    # pass through bit-exactly (zero normal delta sum).
    t_ps, t_ns = oracle[2]
    for i in range(VERT_N):
        if i in UPPER:
            assert float(t_ps[i][0]) == f32_of(CUBE_POS[i][0] + 1.0), "tilt shift broke at %d" % i
        if i in TOPFACE:
            # Full-pipeline faithfulness: the morph kernel renormalizes
            # (stage 1), then mesh_transform's linear-part path renormalizes
            # AGAIN (stage 2) - the world-space entry applies both. Double
            # normalization of (0.5,1,0); direction anchored at the hand-
            # derived normalize((0.5,1,0)) ~ (0.4472, 0.8944, 0).
            want = v3_norm(v3_norm((F(0.5), F(1.0), F(0.0))))
            for k in range(3):
                assert float(t_ns[i][k]) == float(want[k]), "tilt normal broke at %d" % i
            anchor = v3_norm((F(0.5), F(1.0), F(0.0)))
            for k in range(3):
                dd = float(t_ns[i][k]) - float(anchor[k])
                assert (dd < 0.0 and -dd < 2e-7) or (dd >= 0.0 and dd < 2e-7), \
                    "tilt normal direction drifted at %d" % i
        else:
            for k in range(3):
                assert float(t_ns[i][k]) == f32_of(CUBE_NRM[i][k]), "tilt touched normal %d" % i
    # FULL=(1,1): upper verts land at (x+1, 1.5, z) exactly (dyadic).
    f_ps = oracle[5][0]
    for i in UPPER:
        assert float(f_ps[i][0]) == f32_of(CUBE_POS[i][0] + 1.0), "full x broke at %d" % i
        assert float(f_ps[i][1]) == f32_of(1.5), "full y broke at %d" % i
        assert float(f_ps[i][2]) == f32_of(CUBE_POS[i][2]), "full z broke at %d" % i

    mor_glb = pack_scene(*morph_scene(node_weights=[0.25, 0.75], mesh_weights=[0.5, 0.5]))
    mrb_glb = pack_scene(*morph_scene(anim_byte=True, mesh_weights=[1.0, 0.0]))
    mrc_glb = pack_scene(*morph_scene(tangent=True))

    # ---------------- runtime test data ----------------
    rt = []
    rt.append("// --------------------------------------------------------------------")
    rt.append("// GENERATED FILE - DO NOT EDIT BY HAND.")
    rt.append("// Regenerate: gen-morph-oracle.py from the gltf-demo experiment package (run from repo root)")
    rt.append("//")
    rt.append("// Oracle constants for the glTF morph-target tests in")
    rt.append("// runtime/gltf_import_tests.blood (Arc A deepening part 3). The MOR")
    rt.append("// asset witnesses target parsing, default-weight precedence and the")
    rt.append("// CPU delta-blend kernel (numpy f32 mirror); MRB the normalized-byte")
    rt.append("// weight-stream decode; MRC the zeros-default pass-through +")
    rt.append("// TANGENT-delta ignore report. All expected streams are WORLD-space")
    rt.append("// (identity node) and carry the chunker's first-appearance")
    rt.append("// permutation.")
    rt.append("// --------------------------------------------------------------------")
    rt.append("")
    rt.append("namespace niubee.runtime")
    rt.append("")
    rt.append(emit_bytes("MOR_GLB", mor_glb))
    rt.append("")
    rt.append("// MOR shape witnesses: 1 node / 1 mesh record / 1 animation with one")
    rt.append("// weights channel (path 3); 2 targets; node.weights [0.25,0.75]")
    rt.append("// OVERRIDES mesh.weights [0.5,0.5] (precedence witness).")
    rt.append("pub const MOR_NODE_N: u64 = 1u64")
    rt.append("pub const MOR_MESHREC_N: u64 = 1u64")
    rt.append("pub const MOR_ANIM_N: u64 = 1u64")
    rt.append("pub const MOR_TARGET_N: u64 = 2u64")
    rt.append("pub const MOR_VERT_N: u64 = %du64" % VERT_N)
    rt.append("pub const MOR_DURATION: f32 = %s" % lit_f32(1.0))
    rt.append("pub const MOR_DEF_W: [f32; 2] = [%s, %s]" % (lit_f32(0.25), lit_f32(0.75)))
    rt.append("")
    rt.append("// Base geometry (chunk-permuted): positions/normals/uvs.")
    rt.append(emit_f32("MOR_POS", perm_stream([c for p in CUBE_POS for c in p], 3, perm)))
    rt.append(emit_f32("MOR_NRM", perm_stream([c for n in CUBE_NRM for c in n], 3, perm)))
    rt.append(emit_f32("MOR_UV", perm_stream([c for u in CUBE_UV for c in u], 2, perm)))
    rt.append("")
    rt.append("// Raw delta streams as stored on the record (target-major,")
    rt.append("// chunk-permuted): T0 position delta, T1 position delta, T1")
    rt.append("// normal delta (T0 has NO normal delta - zero stream).")
    rt.append(emit_f32("MOR_T0P", perm_stream([c for d in T0_DELTA for c in d], 3, perm)))
    rt.append(emit_f32("MOR_T1P", perm_stream([c for d in T1_DELTA for c in d], 3, perm)))
    rt.append(emit_f32("MOR_T1N", perm_stream([c for d in T1N_DELTA for c in d], 3, perm)))
    rt.append("")
    rt.append("// Morphed WORLD-space oracle streams per pinned weight set")
    rt.append("// (positions then normals; numpy f32 mirror, element-wise exact).")
    for (label, wl), (ps, ns) in zip(wsets, oracle):
        rt.append("// w=(%s, %s)" % (lit_f32(wl[0]), lit_f32(wl[1])))
        rt.append(emit_f32("MOR_W%s_POS" % label, perm_stream(flatten_pos(ps), 3, perm)))
        rt.append(emit_f32("MOR_W%s_NRM" % label, perm_stream(flatten_pos(ns), 3, perm)))
        rt.append("")
    rt.append("// Sampled weights-channel oracle (LINEAR FLOAT VEC2, keys")
    rt.append("// (0,0)->(1,1)): t=0 -> (0,0); t=0.5 -> (0.5,0.5); t=1 -> (1,1);")
    rt.append("// clamped ends hold the keys.")
    rt.append("pub const MOR_SAMP_T0: [f32; 2] = [%s, %s]" % (lit_f32(0.0), lit_f32(0.0)))
    rt.append("pub const MOR_SAMP_T05: [f32; 2] = [%s, %s]" % (lit_f32(0.5), lit_f32(0.5)))
    rt.append("pub const MOR_SAMP_T1: [f32; 2] = [%s, %s]" % (lit_f32(1.0), lit_f32(1.0)))
    rt.append("")
    rt.append("// MRB asset: normalized-BYTE weights animation (keys (0,0)->")
    rt.append("// (127,127) decode to (0,0)->(1,1) exactly) + mesh.weights")
    rt.append("// [1.0, 0.0] fallback (no node.weights). Static defaults are")
    rt.append("// the spire-only set; sampled t=0.5/t=1 reuse the MOR MID/FULL")
    rt.append("// streams (same geometry + deltas).")
    rt.append(emit_bytes("MRB_GLB", mrb_glb))
    rt.append("")
    rt.append("pub const MRB_DEF_W: [f32; 2] = [%s, %s]" % (lit_f32(1.0), lit_f32(0.0)))
    rt.append("")
    rt.append("// MRC asset: NO weights arrays (zeros default -> the static pose")
    rt.append("// passes the base mesh through bit-exactly) + a TANGENT delta key")
    rt.append("// on T0 (recognized-but-unapplied: exactly one ignored-attribute")
    rt.append("// report).")
    rt.append(emit_bytes("MRC_GLB", mrc_glb))
    rt.append("")
    rt.append("pub const MRC_REPORT_N: u64 = 1u64")
    rt.append("")
    rt.append("// Rejection battery: malformed morph structures (code 30),")
    rt.append("// weights-channel malformations (code 29) and container-type")
    rt.append("// errors (code 6). Fail-closed with empty payloads (the shared")
    rt.append("// battery helper asserts this).")
    rt.append("")
    for i, (name, code, data) in enumerate(rejections):
        rt.append('pub const MRR%d_NAME: str = "%s"' % (i, name))
        rt.append("pub const MRR%d_CODE: u64 = %du64" % (i, code))
        rt.append(emit_bytes("MRR%d_BYTES" % i, data))
        rt.append("")

    with open(OUT_RUNTIME, "w") as f:
        f.write("\n".join(rt) + "\n")

    # ---------------- demo data ----------------
    dm = []
    dm.append("// --------------------------------------------------------------------")
    dm.append("// GENERATED FILE - DO NOT EDIT BY HAND.")
    dm.append("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-morph-oracle.py")
    dm.append("//")
    dm.append("// Demo asset for the morph-target witnesses (GD4 scene): the MOR cube")
    dm.append("// GLB (two targets - spire lift + tilt shift, weights-channel")
    dm.append("// animation (0,0)->(1,1) over t in [0,1]) plus its pinned probe")
    dm.append("// constants. The morphed tip/base positions are numpy-f32 oracle")
    dm.append("// values (element-wise exact at the pinned times).")
    dm.append("// --------------------------------------------------------------------")
    dm.append("")
    dm.append("namespace gltf.demo")
    dm.append("")
    dm.append(emit_bytes("GD4_SCENE_GLB", mor_glb))
    dm.append("")
    dm.append("pub const GD4_NODE_N: u64 = 1u64")
    dm.append("pub const GD4_MESHREC_N: u64 = 1u64")
    dm.append("pub const GD4_ANIM_N: u64 = 1u64")
    dm.append("pub const GD4_TARGET_N: u64 = 2u64")
    dm.append("pub const GD4_DUR: f32 = %s" % lit_f32(1.0))
    dm.append("")
    dm.append("// Bind-frame probe: the base top-front-right corner (0.5, 0.5, 0.5)")
    dm.append("// is ink at t=0 (weights (0,0) -> identity fast path) and CLEAR at")
    dm.append("// t=1 (the top face has moved to the spire).")
    dm.append("pub const GD4_BASE_CORNER: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(0.5), lit_f32(0.5), lit_f32(0.5)))
    dm.append("// Base-region ink probe: a point on the base TOP face, shifted")
    dm.append("// left of center so the t=1 sheared side faces stay out of its")
    dm.append("// neighborhood (inked at t=0; count changes at t=1).")
    dm.append("pub const GD4_BASE_PROBE: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(-0.3), lit_f32(0.5), lit_f32(0.0)))
    dm.append("// Tip-frame probe: the displaced top-face center (1.0, 1.5, 0.0) is")
    dm.append("// ink at t=1 (numpy f32 oracle: top verts land at x+1, y=1.5) and")
    dm.append("// CLEAR at t=0.")
    dm.append("pub const GD4_TIP_CENTER: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(1.0), lit_f32(1.5), lit_f32(0.0)))
    dm.append("// Exact t=1 oracle vertex: the +X/+Y/+Z corner (0.5,0.5,0.5) lands")
    dm.append("// at (1.5, 1.5, 0.5) - element-wise exact search witness.")
    dm.append("pub const GD4_TIP_CORNER: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(1.5), lit_f32(1.5), lit_f32(0.5)))
    dm.append("")

    with open(OUT_DEMO, "w") as f:
        f.write("\n".join(dm) + "\n")

    print("wrote %s (%d rejection cases)" % (OUT_RUNTIME, len(rejections)))
    print("wrote %s" % OUT_DEMO)
    print("cube verts:", VERT_N, "upper:", len(UPPER))
    print("w=(0.3,0.6) vert0 pos:", oracle[4][0][0])
    print("w=(0,1) topface nrm vert8:", oracle[2][1][8])


if __name__ == "__main__":
    main()
