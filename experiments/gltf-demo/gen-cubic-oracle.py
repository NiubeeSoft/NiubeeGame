#!/usr/bin/env python3
"""Oracle generator for the glTF CUBICSPLINE interpolation arc (part 5).

Emits TWO outputs:
  experiments/gltf-demo/glb_cubic_data.blood - demo asset + demo constants
                                               (namespace gltf.demo)
  the UNIT-TEST constants block on stdout (or --emit-unit PATH): paste under
  the GENERATED BLOCK banner in runtime/gltf_import_tests.blood (the runtime
  test-data files are lead-owned; the block lives inside the test file).

Assets (all built on ONE flat-shaded 24-vertex unit cube, positions +-0.5,
per-face axis unit normals, per-face UVs; triangle winding self-checked at
generation time against the face normals - CCW-from-outside):
  CUA "cubic"  - the node carries ONE CUBICSPLINE translation channel over
                 t in [0, 2] (keys 0/1/2). Channel design (all dyadic, every
                 pinned value bit-exact in f32):
                   x: values [0, 2, 4]; out@k0 = 1.5, in@k1 = -0.5,
                      out@k1 = 0.5, in@k2 = 1.5 (asymmetric tangent pairs -
                      the midpoints DIFFER from LINEAR at every interior
                      pinned time: 0.546875 vs 0.5 at t=0.25, 1.25 vs 1.0 at
                      t=0.5, 2.875 vs 3.0 at t=1.5).
                   y: values [0, 1, 0]; ALL tangents zero (smoothstep arch:
                      t=0.25 -> 0.15625, NOT the linear 0.25 - the zero-
                      tangent sanity pin).
                   z: constant 1, zero tangents (stays exactly 1).
                 Key 0's in-tangent and key 2's out-tangent are UNREAD by any
                 segment (no adjacent segment); the generator writes zeros
                 (documented convention).
  CUB "rot"    - meshless node, ONE CUBICSPLINE rotation channel (identity ->
                 Rz(180deg) = (0,0,1,0), all tangents zero): witnesses the
                 PER-COMPONENT cubic evaluation + the consumer's normalize
                 discipline (the t=0.5 sample (0,0,0.5,0.5) renormalizes via
                 a correctly-rounded sqrt - bit-reproducible, unlike trig).
  CUO "one"    - single-key CUBICSPLINE (output count 3 = 3x1). PART-6 FLIP:
                 this asset is now a REJECTION case (code 29) - the fetched
                 glTF 2.0 spec text pins "There MUST be at least two
                 keyframes when using this interpolation" (5.8.2, repeated
                 in Appendix C.5), and the importer grew the matching gate.
                 Part 5 had pinned it as an acceptance witness (every sample
                 clamping to the key value); the test keeps its slot with
                 corrected intent (R126 GT_RJ13 precedent). The bytes are
                 unchanged - only the expected verdict flipped.
  LIN twin     - the CUA geometry with a LINEAR sampler (same keys/times):
                 the demo's "cubic motion differs from LINEAR at the pinned
                 midtime" render witness needs a same-shape control.
  SPRD/SPRS    - the sparse-accessor pair: a 4-vert quad whose POSITION
                 accessor is DENSE (SPRD) vs SPARSE (SPRS: base carries
                 [JUNK, p1, JUNK, p3] with JUNK = (9,9,9) distinctive fill;
                 sparse.count 2 replaces elements 0 and 2 from a values
                 stream). The two imports must be ELEMENT-WISE IDENTICAL
                 (materialization witness); the junk fill makes a dropped
                 override fire loudly.

Rejection batteries (fail-closed codes):
  cubic (E_ANIMATION = 29): output count % 3 != 0; output count / 3 != input
    count; NaN tangent bytes (the finiteness gate); single-key sampler (the
    part-6 spec gate - CUO_GLB below carries the bytes, the test expects the
    refusal).
  sparse (E_SPARSE = 11): indices componentType FLOAT; OOR index value;
    sparse.count > accessor count; values bufferView span overflow; values
    componentType mismatch; unknown key inside the sparse object; part 8 adds
    the strictly-increasing enforcement cases - DECREASING [2,0] and
    DUPLICATE [0,0] index streams (spec 3.6.2.3 + schema A.2/A.3 "Indices
    MUST strictly increase"; the part-5 leniency gap CLOSED). The acceptance
    side stays pinned by the SPRD/SPRS dense-twin identity (indices [0,2]:
    strictly increasing WITH a gap).

Oracle method: the Hermite kernel mirror (gt_hermite_comp), the bracket
mirror (gt_bracket), the cubic-stream layout reader (gt_samp_cubic_gen), the
quat_normalize mirror (correctly-rounded sqrt + divide), and the
mat4_xform_affine world-position mirror are reimplemented here with numpy
float32 scalars, which round identically to Blood's f32 ops (verified for
a*b+c patterns in the skin arc: no FMA contraction; sqrt is correctly rounded
per IEEE-754, so the normalize mirror is bit-safe where trig would not be).
Pinned expectations are emitted via lit_f32 (pack->unpack->repr), the same
byte-copy-fidelity pattern as gen-test-glb.py / gen-skin-oracle.py.

CUBICSPLINE CONVENTION (SPEC-VERIFIED, part 6 - the part-5 interop-
verification flag is CLOSED): per-key [inTangent, value, outTangent]
interleaving + duration-scaled endpoint tangents + the standard Hermite
basis h00=2u^3-3u^2+1, h10=u^3-2u^2+u, h01=-2u^3+3u^2, h11=u^3-u^2. The
convention was originally sourced from the task arc brief's spec-table
restatement; part 6 fetched the glTF 2.0 spec v2.0.1 text verbatim
(registry.khronos.org) and confirmed it NORMATIVEly: 5.8.2 pins the per-key
storage order ("an in-tangent, a spline vertex, and an out-tangent"), the
3x output-count rule, and the >=2-keyframe MUST; Appendix C.5 gives the
formula v_t = (2t^3-3t^2+1)*v_k + t_d*(t^3-2t^2+t)*b_k + (-2t^3+3t^2)*
v_{k+1} + t_d*(t^3-t^2)*a_{k+1} - term-for-term this generator's mirror.
The independent-reference empirical backing lives in the sibling
gen-cubic-interop.py generator (polynomial-reproduction asset + f64 spec-
formula reference + element-wise pins). The implementation mirrors THIS
convention operation-for-operation.

Regenerate (repo root):
  <bundled python> experiments/gltf-demo/gen-cubic-oracle.py [--emit-unit PATH]
"""
import json
import math
import os
import struct
import sys

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT_DEMO = os.path.join(ROOT, "experiments", "gltf-demo", "glb_cubic_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A  # 'JSON'
CHUNK_BIN = 0x004E4942   # 'BIN\0'

# Error codes mirror runtime/gltf_import.blood's GLTF_E_* constants.
E_ANIMATION = 29
E_SPARSE = 11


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
# (runtime/gltf_import.blood part 5, runtime/quaternion.blood,
# runtime/math3d.blood). Vec3 = tuple of np.float32. Quat = (x,y,z,w).
# --------------------------------------------------------------------------

def hermite_comp(v0, ot0, v1, it1, dt, u):
    """Blood gt_hermite_comp - operation-for-operation mirror:
      u2 = u*u; u3 = u2*u
      h00 = 2*u3 - 3*u2 + 1        (left-assoc: ((2*u3) - (3*u2)) + 1)
      h10 = u3 - 2*u2 + u          (((u3 - (2*u2)) + u))
      h01 = -2*u3 + 3*u2           ((-(2*u3)) + (3*u2)); (-2)*x == -(2*x) exactly
      h11 = u3 - u2
      p   = h00*v0 + h10*(dt*ot0) + h01*v1 + h11*(dt*it1)  (left-assoc)
    """
    u2 = F(u * u)
    u3 = F(u2 * u)
    h00 = F(F(F(F(2) * u3) - F(F(3) * u2)) + F(1))
    h10 = F(F(u3 - F(F(2) * u2)) + u)
    h01 = F(F(F(F(-2) * u3)) + F(F(3) * u2))
    h11 = F(u3 - u2)
    m0 = F(dt * ot0)
    m1 = F(dt * it1)
    return F(F(F(F(h00 * v0) + F(h10 * m0)) + F(h01 * v1)) + F(h11 * m1))


def bracket(times, t):
    """Blood gt_bracket mirror (non-decreasing key stream; clamped ends;
    interior brackets keep times[i1] > times[i0] STRICTLY)."""
    n = len(times)
    if n == 0:
        return (0, 0, F(0))
    if t <= times[0]:
        return (0, 0, F(0))
    if t >= times[n - 1]:
        return (n - 1, n - 1, F(0))
    lo = 0
    hi = n - 1
    while lo + 1 < hi:
        mid = (lo + hi) // 2
        if times[mid] <= t:
            lo = mid
        else:
            hi = mid
    denom = F(times[hi] - times[lo])
    if denom > F(0):
        u = F(F(t - times[lo]) / denom)
    else:
        u = F(0)
    return (lo, hi, u)


def samp_cubic(times, vals, n, t):
    """Blood gt_samp_cubic_gen mirror: per-key [in(n), value(n), out(n)]
    layout; u == 0 fast path returns key i0's value slot BIT-EXACTLY."""
    i0, i1, u = bracket(times, t)
    ks = i0 * 3 * n
    ks1 = i1 * 3 * n
    vo = ks + n
    vo1 = ks1 + n
    dt = F(times[i1] - times[i0])
    out = []
    for c in range(n):
        if u == F(0):
            out.append(vals[vo + c])
        else:
            out.append(hermite_comp(vals[vo + c], vals[ks + 2 * n + c],
                                    vals[vo1 + c], vals[ks1 + c], dt, u))
    return tuple(out)


def quat_normalize_mirror(q):
    """Blood quat_normalize mirror: l = sqrt(x*x + y*y + z*z + w*w)
    LEFT-associative; l < 1e-8 -> identity; else component-wise DIVIDE
    (correctly-rounded sqrt + divide are IEEE-exact -> bit-reproducible)."""
    d = F(F(F(q[0] * q[0] + q[1] * q[1]) + q[2] * q[2]) + q[3] * q[3])
    l = F(math.sqrt(float(d)))
    if l < F(1.0e-8):
        return (F(0), F(0), F(0), F(1))
    return (F(q[0] / l), F(q[1] / l), F(q[2] / l), F(q[3] / l))


def mat4_xform_affine(m, p):
    """Blood mat4_xform_affine mirror (chained-add order). m column-major."""
    x = F(F(F(F(m[0] * p[0]) + F(m[4] * p[1])) + F(m[8] * p[2])) + m[12])
    y = F(F(F(F(m[1] * p[0]) + F(m[5] * p[1])) + F(m[9] * p[2])) + m[13])
    z = F(F(F(F(m[2] * p[0]) + F(m[6] * p[1])) + F(m[10] * p[2])) + m[14])
    return (x, y, z)


def trans_mat(t):
    """Pure translation Mat4 (column-major). The CUA node is a ROOT with an
    identity static pose and an animated translation-only channel, so the
    animated world matrix reduces to T(sampled t) component-exactly (the
    identity multiplies in quat_to_mat4/mat4_scale lanes are exact: no -0
    contamination on these component values - verified by the disjointness
    assertions below)."""
    return [F(1), F(0), F(0), F(0), F(0), F(1), F(0), F(0),
            F(0), F(0), F(1), F(0), t[0], t[1], t[2], F(1)]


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


# --------------------------------------------------------------------------
# The cube (flat-shaded, 24 verts) - identical table to the morph generator.
# --------------------------------------------------------------------------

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
    CUBE_UV.extend([(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)])
    CUBE_IDX.extend([_base + 0, _base + 1, _base + 2, _base + 0, _base + 2, _base + 3])

VERT_N = len(CUBE_POS)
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

# --------------------------------------------------------------------------
# CUBICSPLINE channel tables (all dyadic; hand-verifiable).
# --------------------------------------------------------------------------

CUA_TIMES = [0.0, 1.0, 2.0]
# Per key: [inTangent(3), value(3), outTangent(3)] - the spec layout.
# Key 0's in-tangent / key 2's out-tangent are UNREAD (no adjacent segment);
# zeros written (documented convention).
CUA_OUT_KEYS = [
    [(0.0, 0.0, 0.0), (0.0, 0.0, 1.0), (1.5, 0.0, 0.0)],    # key 0
    [(-0.5, 0.0, 0.0), (2.0, 1.0, 1.0), (0.5, 0.0, 0.0)],   # key 1
    [(1.5, 0.0, 0.0), (4.0, 0.0, 1.0), (0.0, 0.0, 0.0)],    # key 2
]
CUA_OUT = [c for k in CUA_OUT_KEYS for slot in k for c in slot]
assert len(CUA_OUT) == 27

# LINEAR twin output (same keys, LINEAR layout: 9 floats).
LIN_OUT = [c for k in CUA_OUT_KEYS for c in k[1]]

# Pinned sample times + the expected node translations (oracle-mirrored).
CUA_PIN_TIMES = [-1.0, 0.0, 0.25, 0.5, 1.0, 1.5, 2.0, 3.0]


def cua_translation(t):
    return samp_cubic([F(x) for x in CUA_TIMES], [F(x) for x in CUA_OUT], 3, F(t))


def lin_translation(t):
    """LINEAR twin mirror: a + (b - a) * u (the pinned LINEAR formula)."""
    times = [F(x) for x in CUA_TIMES]
    vals = [F(x) for x in LIN_OUT]
    i0, i1, u = bracket(times, F(t))
    o0 = i0 * 3
    o1 = i1 * 3
    if u == F(0):
        return (vals[o0], vals[o0 + 1], vals[o0 + 2])
    return tuple(F(vals[o0 + c] + F((vals[o1 + c] - vals[o0 + c]) * u)) for c in range(3))


# Rotation channel (CUB): identity -> Rz(180deg), zero tangents.
CUB_OUT_KEYS = [
    [(0.0, 0.0, 0.0, 0.0), (0.0, 0.0, 0.0, 1.0), (0.0, 0.0, 0.0, 0.0)],
    [(0.0, 0.0, 0.0, 0.0), (0.0, 0.0, 1.0, 0.0), (0.0, 0.0, 0.0, 0.0)],
]
CUB_OUT = [c for k in CUB_OUT_KEYS for slot in k for c in slot]
assert len(CUB_OUT) == 24
CUB_TIMES = [0.0, 1.0]


def cub_quat(t):
    q = samp_cubic([F(x) for x in CUB_TIMES], [F(x) for x in CUB_OUT], 4, F(t))
    return quat_normalize_mirror(q)


# Single-key cubic (CUO): every sample clamps to the key value.
CUO_TIMES = [0.5]
CUO_OUT_KEYS = [
    [(0.0, 0.0, 0.0), (1.0, 2.0, 3.0), (0.0, 0.0, 0.0)],
]
CUO_OUT = [c for k in CUO_OUT_KEYS for slot in k for c in slot]

# --------------------------------------------------------------------------
# Scene builders.
# --------------------------------------------------------------------------
# CUA/LIN accessor layout (fixed):
#   0 POSITION (VEC3 f32)   1 NORMAL (VEC3 f32)     2 TEXCOORD_0 (VEC2 f32)
#   3 indices (SCALAR u16)  4 anim times (SCALAR)   5 anim output (VEC3 f32)

def cube_scene(out_vals, interp, out_count=None):
    """Build (jobj, chunks) for the cube + one animation channel. interp is
    "CUBICSPLINE" or "LINEAR"; out_count overrides the output accessor count
    (rejection mutations); out_vals may be shortened/padded for those."""
    pos_c = pack_f32_triples(CUBE_POS)
    nrm_c = pack_f32_triples(CUBE_NRM)
    uv_c = pack_f32_pairs(CUBE_UV)
    idx_c = pack_u16_stream(CUBE_IDX)
    tim_c = pack_f32_stream(CUA_TIMES)
    out_c = pack_f32_stream(out_vals)
    chunks = [pos_c, nrm_c, uv_c, idx_c, tim_c, out_c]
    # The accessor `count` field is ROWS (elements), not floats: a VEC3
    # output of F floats carries count = F / 3.
    cnt = out_count if out_count is not None else len(out_vals) // 3
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-cubic-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "CubicRoot", "mesh": 0}],
        "meshes": [{"primitives": [{
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3, "mode": 4, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {
            "baseColorFactor": [0.9, 0.5, 0.1, 1.0],
            "metallicFactor": 0.0, "roughnessFactor": 0.6}}],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": VERT_N, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5123, "count": len(CUBE_IDX), "type": "SCALAR"},
            {"bufferView": 4, "componentType": 5126, "count": len(CUA_TIMES), "type": "SCALAR"},
            {"bufferView": 5, "componentType": 5126, "count": cnt, "type": "VEC3"},
        ],
        "animations": [{
            "name": "cubicMove",
            "samplers": [{"input": 4, "output": 5, "interpolation": interp}],
            "channels": [{"sampler": 0, "target": {"node": 0, "path": "translation"}}],
        }],
        "buffers": [{"byteLength": sum(len(c) for c in chunks)}],
        "bufferViews": [{"buffer": 0, "byteOffset": sum(len(c) for c in chunks[:i]),
                         "byteLength": len(c)} for i, c in enumerate(chunks)],
    }
    return jobj, chunks


def rot_scene():
    """Meshless-node CUBICSPLINE rotation scene."""
    tim_c = pack_f32_stream(CUB_TIMES)
    out_c = pack_f32_stream(CUB_OUT)
    chunks = [tim_c, out_c]
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-cubic-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "RotRoot"}],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": len(CUB_TIMES), "type": "SCALAR"},
            {"bufferView": 1, "componentType": 5126, "count": len(CUB_OUT) // 4, "type": "VEC4"},
        ],
        "animations": [{
            "name": "cubicSpin",
            "samplers": [{"input": 0, "output": 1, "interpolation": "CUBICSPLINE"}],
            "channels": [{"sampler": 0, "target": {"node": 0, "path": "rotation"}}],
        }],
        "buffers": [{"byteLength": sum(len(c) for c in chunks)}],
        "bufferViews": [{"buffer": 0, "byteOffset": sum(len(c) for c in chunks[:i]),
                         "byteLength": len(c)} for i, c in enumerate(chunks)],
    }
    return jobj, chunks


def one_key_scene():
    """Single-key CUBICSPLINE acceptance scene (cube, no animation degeneracy
    issues: input count 1, output count 3 = 3x1)."""
    pos_c = pack_f32_triples(CUBE_POS)
    nrm_c = pack_f32_triples(CUBE_NRM)
    uv_c = pack_f32_pairs(CUBE_UV)
    idx_c = pack_u16_stream(CUBE_IDX)
    tim_c = pack_f32_stream(CUO_TIMES)
    out_c = pack_f32_stream(CUO_OUT)
    chunks = [pos_c, nrm_c, uv_c, idx_c, tim_c, out_c]
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-cubic-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "CubicRoot", "mesh": 0}],
        "meshes": [{"primitives": [{
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3, "mode": 4, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {
            "baseColorFactor": [0.2, 0.6, 0.9, 1.0],
            "metallicFactor": 0.0, "roughnessFactor": 0.5}}],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5126, "count": VERT_N, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": VERT_N, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5123, "count": len(CUBE_IDX), "type": "SCALAR"},
            {"bufferView": 4, "componentType": 5126, "count": 1, "type": "SCALAR"},
            {"bufferView": 5, "componentType": 5126, "count": 3, "type": "VEC3"},
        ],
        "animations": [{
            "name": "cubicHold",
            "samplers": [{"input": 4, "output": 5, "interpolation": "CUBICSPLINE"}],
            "channels": [{"sampler": 0, "target": {"node": 0, "path": "translation"}}],
        }],
        "buffers": [{"byteLength": sum(len(c) for c in chunks)}],
        "bufferViews": [{"buffer": 0, "byteOffset": sum(len(c) for c in chunks[:i]),
                         "byteLength": len(c)} for i, c in enumerate(chunks)],
    }
    return jobj, chunks


# --------------------------------------------------------------------------
# Sparse-accessor pair (quad geometry).
# --------------------------------------------------------------------------
# Quad: 4 verts (CCW from +Z), uv, u16 indices [0,1,2,0,2,3].
QUAD_POS = [(-0.5, -0.5, 0.0), (0.5, -0.5, 0.0), (0.5, 0.5, 0.0), (-0.5, 0.5, 0.0)]
QUAD_UV = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]
QUAD_IDX = [0, 1, 2, 0, 2, 3]
QUAD_JUNK = (9.0, 9.0, 9.0)  # distinctive base fill at the overridden slots


def check_quad_winding():
    for tri in ((0, 1, 2), (0, 2, 3)):
        a = QUAD_POS[tri[0]]
        b = QUAD_POS[tri[1]]
        c = QUAD_POS[tri[2]]
        e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
        cr = (e1[1] * e2[2] - e1[2] * e2[1],
              e1[2] * e2[0] - e1[0] * e2[2],
              e1[0] * e2[1] - e1[1] * e2[0])
        assert cr[2] > 0.0, "quad triangle winds inward"


check_quad_winding()


def sparse_scene(sparse=True, **mutations):
    """Build (jobj, chunks) for the sparse/dense quad pair.
    Layout: 0 POSITION (dense or sparse), 1 TEXCOORD_0, 2 indices,
            3 sparse indices (u16), 4 sparse values (f32 VEC3).
    Mutations (rejection battery): indices_ct / index_oor / count_gt /
    values_span / values_ct / unknown_key / indices_dec / indices_dup
    (the last two are the part-8 strictly-increasing enforcement cases:
    spec 3.6.2.3 + schema A.2/A.3 "Indices MUST strictly increase" -
    decreasing [2,0] and duplicate [0,0] streams refuse E_SPARSE)."""
    base_pos = [QUAD_JUNK, QUAD_POS[1], QUAD_JUNK, QUAD_POS[3]] if sparse else QUAD_POS
    pos_c = pack_f32_triples(base_pos)
    uv_c = pack_f32_pairs(QUAD_UV)
    idx_c = pack_u16_stream(QUAD_IDX)
    sp_idx_c = pack_u16_stream([0, 2])
    sp_val_c = pack_f32_triples([QUAD_POS[0], QUAD_POS[2]])
    chunks = [pos_c, uv_c, idx_c, sp_idx_c, sp_val_c]

    pos_acc = {"bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"}
    if sparse:
        sp = {"count": 2,
              "indices": {"bufferView": 3, "byteOffset": 0, "componentType": 5123},
              "values": {"bufferView": 4, "byteOffset": 0}}
        mut = mutations.get("what")
        if mut == "indices_ct":
            sp["indices"]["componentType"] = 5126
        elif mut == "index_oor":
            chunks[3] = pack_u16_stream([0, 4])
        elif mut == "count_gt":
            sp["count"] = 5
        elif mut == "values_span":
            chunks[4] = sp_val_c[:12]  # one element short of the payload
        elif mut == "values_ct":
            sp["values"]["componentType"] = 5121
        elif mut == "unknown_key":
            sp["foo"] = 1
        elif mut == "indices_dec":
            chunks[3] = pack_u16_stream([2, 0])  # DECREASING: part-8 refusal
        elif mut == "indices_dup":
            chunks[3] = pack_u16_stream([0, 0])  # DUPLICATE: part-8 refusal
        pos_acc["sparse"] = sp
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-cubic-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "QuadRoot", "mesh": 0}],
        "meshes": [{"primitives": [{
            "attributes": {"POSITION": 0, "TEXCOORD_0": 1},
            "indices": 2, "mode": 4, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {
            "baseColorFactor": [0.3, 0.8, 0.4, 1.0],
            "metallicFactor": 0.0, "roughnessFactor": 0.7}}],
        "accessors": [
            pos_acc,
            {"bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC2"},
            {"bufferView": 2, "componentType": 5123, "count": 6, "type": "SCALAR"},
        ],
        "buffers": [{"byteLength": sum(len(c) for c in chunks)}],
        "bufferViews": [{"buffer": 0, "byteOffset": sum(len(c) for c in chunks[:i]),
                         "byteLength": len(c)} for i, c in enumerate(chunks)],
    }
    return jobj, chunks


# --------------------------------------------------------------------------
# Oracle constants (mirrored; asserted against hand computation).
# --------------------------------------------------------------------------

def hand_checks():
    """Hand-computed cross-checks of the mirrored kernel (the brief's
    analytic midpoints). Aborts the generator on any drift."""
    # Segment 0->1 at u=0.25 / u=0.5 (x channel): 0.546875 / 1.25.
    t025 = cua_translation(0.25)
    assert t025[0] == F(0.546875), t025
    assert t025[1] == F(0.15625), t025   # smoothstep y (zero tangents)
    assert t025[2] == F(1.0), t025
    t05 = cua_translation(0.5)
    assert t05 == (F(1.25), F(0.5), F(1.0)), t05
    # Segment 1->2 at u=0.5 (x channel): 2.875.
    t15 = cua_translation(1.5)
    assert t15 == (F(2.875), F(0.5), F(1.0)), t15
    # Exact key hits (u == 0 fast path) + clamped ends.
    assert cua_translation(0.0) == (F(0.0), F(0.0), F(1.0))
    assert cua_translation(1.0) == (F(2.0), F(1.0), F(1.0))
    assert cua_translation(2.0) == (F(4.0), F(0.0), F(1.0))
    assert cua_translation(-1.0) == (F(0.0), F(0.0), F(1.0))
    assert cua_translation(3.0) == (F(4.0), F(0.0), F(1.0))
    # LINEAR twin differs at every interior pinned time (the motion witness).
    assert lin_translation(0.25) == (F(0.5), F(0.25), F(1.0))
    assert lin_translation(0.5) == (F(1.0), F(0.5), F(1.0))
    assert lin_translation(1.5) == (F(3.0), F(0.5), F(1.0))
    # Endpoint continuity (algebraic): the Hermite basis at u=1 reproduces
    # the next key's value exactly for arbitrary inputs (h(1) = (0,0,1,0)).
    assert hermite_comp(F(7.25), F(-3.5), F(2.0), F(9.125), F(1.0), F(1.0)) == F(2.0)
    # Rotation: endpoints exact; mid renormalizes through sqrt(0.5).
    assert cub_quat(0.0) == (F(0.0), F(0.0), F(0.0), F(1.0))
    assert cub_quat(1.0) == (F(0.0), F(0.0), F(1.0), F(0.0))
    qm = cub_quat(0.5)
    l = F(math.sqrt(0.5))
    assert qm[0] == F(0.0) and qm[1] == F(0.0)
    assert qm[2] == F(F(0.5) / l) and qm[3] == F(F(0.5) / l), qm
    # Disjointness: the cubic and LINEAR corner sets at t=0.5 never collide
    # (offset (0.25,0,0) is not a difference of two local cube corners).
    tc = cua_translation(0.5)
    tl = lin_translation(0.5)
    cubic_corners = set()
    linear_corners = set()
    for p in CUBE_POS:
        cubic_corners.add((F(p[0] + tc[0]), F(p[1] + tc[1]), F(p[2] + tc[2])))
        linear_corners.add((F(p[0] + tl[0]), F(p[1] + tl[1]), F(p[2] + tl[2])))
    assert not (cubic_corners & linear_corners), "corner sets collide"


hand_checks()

# World-space corner witnesses (t=0.5, the +X+Y+Z local corner (+0.5,+0.5,+0.5)
# through the mat4_xform_affine mirror with the translation world matrix).
CORNER_LOCAL = (0.5, 0.5, 0.5)
TC_MID = cua_translation(0.5)
TL_MID = lin_translation(0.5)
CORNER_CUBIC_MID = mat4_xform_affine(trans_mat(TC_MID), tuple(F(c) for c in CORNER_LOCAL))
CORNER_LINEAR_MID = mat4_xform_affine(trans_mat(TL_MID), tuple(F(c) for c in CORNER_LOCAL))
assert CORNER_CUBIC_MID == (F(1.75), F(1.0), F(1.5)), CORNER_CUBIC_MID
assert CORNER_LINEAR_MID == (F(1.5), F(1.0), F(1.5)), CORNER_LINEAR_MID
# t=0 corner (sanity) + t=1 endpoint corner (the carried BMP frame).
CORNER_CUBIC_T0 = mat4_xform_affine(trans_mat(cua_translation(0.0)), tuple(F(c) for c in CORNER_LOCAL))
assert CORNER_CUBIC_T0 == (F(0.5), F(0.5), F(1.5)), CORNER_CUBIC_T0
CORNER_CUBIC_T1 = mat4_xform_affine(trans_mat(cua_translation(2.0)), tuple(F(c) for c in CORNER_LOCAL))
assert CORNER_CUBIC_T1 == (F(4.5), F(0.5), F(1.5)), CORNER_CUBIC_T1
# Top-face-center probe at t=0 (the motion region probe).
PROBE_TOP_T0 = (F(0.0), F(0.5), F(1.0))

# Segment-join CONTINUITY probes: the f32 neighbours of key 1's time from
# BELOW and ABOVE. The curve must approach the key value continuously from
# both sides (the exact key hit itself is the u==0 fast-path pin). Values
# are oracle-mirrored (whatever f32 rounding produces at these u is the
# pinned expectation - the mirror rounds identically). BIT-level f32
# neighbours (math.nextafter works in f64 - its result would round BACK to
# 1.0 in f32; the f32 ulp below 1.0 is 2^-24, far coarser).
def f32_bits_adj(x, delta):
    b = struct.pack("<f", float(x))
    i = struct.unpack("<I", b)[0]
    return struct.unpack("<f", struct.pack("<I", i + delta))[0]


CONT_L_T = F(f32_bits_adj(1.0, -1))   # largest f32 < 1.0
CONT_R_T = F(f32_bits_adj(1.0, 1))    # smallest f32 > 1.0
CONT_L_V = cua_translation(float(CONT_L_T))
CONT_R_V = cua_translation(float(CONT_R_T))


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
        lines.append(indent + ", ".join(str(v) + "u64" for v in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


def emit_i64(name, vals, per_line=12, indent="    "):
    lines = ["pub const %s: [i64; %d] = [" % (name, len(vals))]
    for i in range(0, len(vals), per_line):
        chunk = vals[i:i + per_line]
        lines.append(indent + ", ".join(str(v) + "i64" for v in chunk) + ",")
    lines.append("]")
    return "\n".join(lines)


# --------------------------------------------------------------------------
# Main.
# --------------------------------------------------------------------------

def main():
    emit_unit = None
    if "--emit-unit" in sys.argv:
        emit_unit = sys.argv[sys.argv.index("--emit-unit") + 1]

    # ---- assets ----
    cua_j, cua_c = cube_scene(CUA_OUT, "CUBICSPLINE")
    cua_glb = glb_pack(cua_j, b"".join(cua_c))
    lin_j, lin_c = cube_scene(LIN_OUT, "LINEAR")
    lin_glb = glb_pack(lin_j, b"".join(lin_c))
    cub_j, cub_c = rot_scene()
    cub_glb = glb_pack(cub_j, b"".join(cub_c))
    cuo_j, cuo_c = one_key_scene()
    cuo_glb = glb_pack(cuo_j, b"".join(cuo_c))
    spd_j, spd_c = sparse_scene(sparse=False)
    spd_glb = glb_pack(spd_j, b"".join(spd_c))
    sps_j, sps_c = sparse_scene(sparse=True)
    sps_glb = glb_pack(sps_j, b"".join(sps_c))

    # ---- cubic rejection battery (code 29) ----
    cubic_rejections = []

    def add_rj(name, code, jobj_mut=None, chunk_mut=None):
        j = json.loads(json.dumps(cua_j))
        ch = list(cua_c)
        if jobj_mut is not None:
            jobj_mut(j)
        if chunk_mut is not None:
            chunk_mut(ch)
        cubic_rejections.append((name, code, glb_pack(j, b"".join(ch))))

    # Output count 7: 7 % 3 != 0 (the modulo branch). Span stays valid
    # (7 rows fit the 108-byte view), so the count rule is the refuser.
    add_rj("cubic_count_mod3", E_ANIMATION,
           lambda j: j["accessors"][5].__setitem__("count", 7))
    # Output count 6: divisible by 3 but 6/3 = 2 != input count 3 (the
    # division branch).
    add_rj("cubic_count_div", E_ANIMATION,
           lambda j: j["accessors"][5].__setitem__("count", 6))
    # NaN tangent bytes (the output finiteness gate; count rule passes).
    def nan_tangent(ch):
        b = bytearray(ch[5])
        struct.pack_into("<f", b, 0, float("nan"))
        ch[5] = bytes(b)
    add_rj("cubic_nan_tangent", E_ANIMATION, None, nan_tangent)

    # ---- sparse rejection battery (code 11) ----
    # Part 8 appends indices_dec / indices_dup (the strictly-increasing
    # enforcement cases); the six pre-existing entries KEEP their slots and
    # bytes (SPRR0-SPRR5 unchanged - verified by regeneration diff).
    sparse_rejections = []
    for mut_name in ("indices_ct", "index_oor", "count_gt", "values_span",
                     "values_ct", "unknown_key", "indices_dec", "indices_dup"):
        sj, sc = sparse_scene(sparse=True, what=mut_name)
        sparse_rejections.append(("sparse_" + mut_name, E_SPARSE,
                                  glb_pack(sj, b"".join(sc))))

    # ---- demo file ----
    dm = []
    dm.append("// --------------------------------------------------------------------")
    dm.append("// GENERATED FILE - DO NOT EDIT BY HAND.")
    dm.append("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-cubic-oracle.py")
    dm.append("//")
    dm.append("// Demo asset for the CUBICSPLINE witnesses (GD6 scene): the cube GLB")
    dm.append("// with its CUBICSPLINE translation channel + the LINEAR-twin control")
    dm.append("// GLB (the motion-differs-from-LINEAR witness) + pinned probe")
    dm.append("// constants. The corner positions are numpy-f32 oracle values")
    dm.append("// (element-wise exact at the pinned times).")
    dm.append("// --------------------------------------------------------------------")
    dm.append("")
    dm.append("namespace gltf.demo")
    dm.append("")
    dm.append(emit_bytes("GD6_SCENE_GLB", cua_glb))
    dm.append("")
    dm.append(emit_bytes("GD6_LIN_GLB", lin_glb))
    dm.append("")
    dm.append(emit_f32("GD6_CORNER_CUBIC_MID", CORNER_CUBIC_MID))
    dm.append("")
    dm.append(emit_f32("GD6_CORNER_LINEAR_MID", CORNER_LINEAR_MID))
    dm.append("")
    dm.append(emit_f32("GD6_CORNER_CUBIC_T0", CORNER_CUBIC_T0))
    dm.append("")
    dm.append(emit_f32("GD6_CORNER_CUBIC_T1", CORNER_CUBIC_T1))
    dm.append("")
    dm.append(emit_f32("GD6_PROBE_TOP_T0", PROBE_TOP_T0))
    dm.append("")
    dm.append("pub const GD6_NODE_N: u64 = 1u64")
    dm.append("pub const GD6_MESHREC_N: u64 = 1u64")
    dm.append("pub const GD6_ANIM_N: u64 = 1u64")
    dm.append("pub const GD6_T_MID: f32 = 0.5f32")
    dm.append("")
    with open(OUT_DEMO, "w") as f:
        f.write("\n".join(dm) + "\n")
    print("wrote %s" % OUT_DEMO)

    # ---- unit-test constants block ----
    ut = []
    ut.append("// ===========================================================================")
    ut.append("// GENERATED BLOCK - DO NOT EDIT BY HAND.")
    # R125 lesson: runtime/ files must never contain the "experiments/" path
    # substring (comment-only references trip the separation lint's plain
    # grep) - name the generator by package, not full path.
    ut.append("// Produced by the gltf.demo package's gen-cubic-oracle.py generator")
    ut.append("// (CUBICSPLINE + sparse arc, part 5; part 8 appends the sparse")
    ut.append("// strictly-increasing enforcement cases SPRR6/SPRR7 - the six")
    ut.append("// pre-existing SPRR entries keep their slots and bytes). Regenerate:")
    ut.append("// run the generator with --emit-unit and diff this block against the")
    ut.append("// fresh output (deterministic: identical bytes).")
    ut.append("// ===========================================================================")
    ut.append("")
    ut.append(emit_bytes("CUA_GLB", cua_glb))
    ut.append("")
    ut.append(emit_bytes("CUB_GLB", cub_glb))
    ut.append("")
    # Part 6: CUO_GLB is the single-key REJECTION asset (spec 5.8.2/C.5
    # "MUST be at least two keyframes"); the test expects code 29. Bytes
    # unchanged from part 5 - only the expected verdict flipped.
    ut.append("// case: cubic_one_key -> code 29 (part-6 spec gate; the part-5")
    ut.append("// acceptance pin flipped with corrected intent - see the docstring).")
    ut.append(emit_bytes("CUO_GLB", cuo_glb))
    ut.append("")
    ut.append(emit_bytes("SPRD_GLB", spd_glb))
    ut.append("")
    ut.append(emit_bytes("SPRS_GLB", sps_glb))
    ut.append("")
    # Pinned translation oracle (CUA channel).
    for ti, t in enumerate(CUA_PIN_TIMES):
        tv = cua_translation(t)
        ut.append(emit_f32("CUA_T%d" % ti, tv))
        ut.append("")
    ut.append(emit_f32("CUA_PIN_TIMES", [F(t) for t in CUA_PIN_TIMES]))
    ut.append("")
    # Rotation oracle (CUB channel).
    for ti, t in enumerate(CUB_TIMES + [0.5]):
        qv = cub_quat(t)
        label = "T0" if t == 0.0 else ("T1" if t == 1.0 else "TMID")
        ut.append(emit_f32("CUB_Q_%s" % label, qv))
        ut.append("")
    # Single-key value (CUO).
    ut.append(emit_f32("CUO_VAL", [F(1.0), F(2.0), F(3.0)]))
    ut.append("")
    # World-space corner oracles (the unit-test world witnesses mirror the
    # demo's GD6 corner constants - same values, runtime namespace).
    ut.append(emit_f32("CUA_CORNER_CUBIC_MID", CORNER_CUBIC_MID))
    ut.append("")
    ut.append(emit_f32("CUA_CORNER_LINEAR_MID", CORNER_LINEAR_MID))
    ut.append("")
    ut.append(emit_f32("CUA_CORNER_CUBIC_T0", CORNER_CUBIC_T0))
    ut.append("")
    # Continuity probes (near-key from both sides of key 1).
    ut.append("pub const CU_CONT_L_T: f32 = %s" % lit_f32(CONT_L_T))
    ut.append("pub const CU_CONT_R_T: f32 = %s" % lit_f32(CONT_R_T))
    ut.append("")
    ut.append(emit_f32("CU_CONT_L_V", CONT_L_V))
    ut.append("")
    ut.append(emit_f32("CU_CONT_R_V", CONT_R_V))
    ut.append("")
    # Rejection batteries.
    for i, (name, code, data) in enumerate(cubic_rejections):
        ut.append("// case %d: %s -> code %d" % (i, name, code))
        ut.append("pub const CRR%d_NAME: str = \"%s\"" % (i, name))
        ut.append("pub const CRR%d_CODE: u64 = %du64" % (i, code))
        ut.append(emit_bytes("CRR%d_BYTES" % i, data))
        ut.append("")
    for i, (name, code, data) in enumerate(sparse_rejections):
        ut.append("// case %d: %s -> code %d" % (i, name, code))
        ut.append("pub const SPRR%d_NAME: str = \"%s\"" % (i, name))
        ut.append("pub const SPRR%d_CODE: u64 = %du64" % (i, code))
        ut.append(emit_bytes("SPRR%d_BYTES" % i, data))
        ut.append("")

    block = "\n".join(ut) + "\n"
    if emit_unit:
        with open(emit_unit, "w") as f:
            f.write(block)
        print("wrote %s" % emit_unit)
    else:
        sys.stdout.write(block)


if __name__ == "__main__":
    main()
