#!/usr/bin/env python3
"""Oracle generator for the glTF skin+animation arc (Arc A deepening part 2).

Emits TWO files:
  runtime/gltf_skin_test_data.blood      - unit-test assets + oracle constants
                                           (namespace niubee.runtime)
  experiments/gltf-demo/glb_skin_data.blood - demo asset + demo constants
                                           (namespace gltf.demo)

Assets:
  SKA "arm"   - two-bone chain (JointA -> JointB), a 6-vertex bar weighted
                100% rigid per segment, one rotation channel swinging JointA
                from identity to Rz(+90deg) over t in [0, 1]. Mesh node is
                identity, so bind-pose skinning output == bind positions
                EXACTLY at t=0. Node declaration order is shuffled relative
                to BFS order so the OUTPUT-space joint/channel remap is
                visible (source joints [0,1] -> output [1,2]).
  SKL "lbs"   - two-joint linear-blend case: a quad weighted (0.3, 0.6, 0, 0)
                across joints 0/1 (weights deliberately NOT summing to 1, so
                the kernel's normalization is load-bearing - dropping it
                fires the oracle), plus a zero-weight vertex exercising the
                identity fallback. Rotation keys stay under the slerp
                near-parallel threshold (dot > 0.9995) at every pinned time,
                so the ENTIRE pipeline runs through trig-free branches and
                every pinned value is bit-exact against the numpy f32 mirror
                below (no libm dependence).

Oracle method: the kernel mirrors (quat_normalize / quat_to_mat4 / mat4_mul /
mat4_translate / mat4_scale / mat4_xform_affine / v3_norm / the weight
normalization + slot-order blend accumulation) are reimplemented here with
numpy float32 scalars, which round identically to Blood's f32 ops (verified:
no FMA contraction - blood test bits == numpy bits on a*b+c patterns).
Pinned expectations are emitted via lit_f32 (pack->unpack->repr), the same
byte-copy-fidelity pattern as gen-test-glb.py.

Regenerate (repo root):
  <bundled python> experiments/gltf-demo/gen-skin-oracle.py
"""
import copy
import json
import math
import os
import struct

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT_RUNTIME = os.path.join(ROOT, "runtime", "gltf_skin_test_data.blood")
OUT_DEMO = os.path.join(ROOT, "experiments", "gltf-demo", "glb_skin_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A  # 'JSON'
CHUNK_BIN = 0x004E4942   # 'BIN\0'

# Error codes mirror runtime/gltf_import.blood's GLTF_E_* constants.
E_FIELD = 6
E_SKIN = 18
E_ANIMATION = 29


# --------------------------------------------------------------------------
# f32 helpers (lit_f32 pattern from gen-test-glb.py: exact bit round-trip).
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
# (runtime/math3d.blood, runtime/quaternion.blood, runtime/gltf_import.blood).
# Mat4 = list of 16 np.float32, column-major (element(row r, col c) = m[c*4+r]).
# Quat = tuple (x, y, z, w) of np.float32. Vec3 = tuple of np.float32.
# --------------------------------------------------------------------------

def mat4_identity():
    return [F(1), F(0), F(0), F(0), F(0), F(1), F(0), F(0),
            F(0), F(0), F(1), F(0), F(0), F(0), F(0), F(1)]


def mat4_mul(a, b):
    # Blood: acc = 0; acc = acc + a.m[k*4+row] * b.m[col*4+k]; k ascending.
    out = [F(0)] * 16
    for col in range(4):
        for row in range(4):
            acc = F(0)
            for k in range(4):
                acc = F(acc + F(a[k * 4 + row] * b[col * 4 + k]))
            out[col * 4 + row] = acc
    return out


def mat4_translate(v):
    return [F(1), F(0), F(0), F(0), F(0), F(1), F(0), F(0),
            F(0), F(0), F(1), F(0), v[0], v[1], v[2], F(1)]


def mat4_scale(v):
    return [v[0], F(0), F(0), F(0), F(0), v[1], F(0), F(0),
            F(0), F(0), v[2], F(0), F(0), F(0), F(0), F(1)]


def quat_identity():
    return (F(0), F(0), F(0), F(1))


def quat_normalize(q):
    # Blood: l = sqrt(x*x + y*y + z*z + w*w) LEFT-associative; if l < 1e-8
    # -> identity; else PER-COMPONENT division q.x / l (NOT reciprocal mult).
    l = F(math.sqrt(float(((q[0] * q[0] + q[1] * q[1]) + q[2] * q[2]) + q[3] * q[3])))
    if l < F(1e-8):
        return quat_identity()
    return (F(q[0] / l), F(q[1] / l), F(q[2] / l), F(q[3] / l))


def quat_to_mat4(q):
    # Blood quaternion.blood quat_to_mat4 - exact expression tree.
    x, y, z, w = q
    x2 = F(x + x)
    y2 = F(y + y)
    z2 = F(z + z)
    xx = F(x * x2)
    xy = F(x * y2)
    xz = F(x * z2)
    yy = F(y * y2)
    yz = F(y * z2)
    zz = F(z * z2)
    wx = F(w * x2)
    wy = F(w * y2)
    wz = F(w * z2)
    return [F(F(1) - F(yy + zz)), F(xy + wz), F(xz - wy), F(0),
            F(xy - wz), F(F(1) - F(xx + zz)), F(yz + wx), F(0),
            F(xz + wy), F(yz - wx), F(F(1) - F(xx + yy)), F(0),
            F(0), F(0), F(0), F(1)]


def slerp_linear(a, b, t):
    # Blood quat_slerp NEAR-PARALLEL branch only (dot > 0.9995 after sign
    # handling): r = a + (bb - a) * t per component, then quat_normalize.
    # Dot mirrors Blood's LEFT-associative expression exactly.
    dot = F(((a[0] * b[0] + a[1] * b[1]) + a[2] * b[2]) + a[3] * b[3])
    if dot < F(0):
        bb = (-b[0], -b[1], -b[2], -b[3])
        dot = F(-dot)
    else:
        bb = b
    assert dot > F(0.9995), "oracle asset left the near-parallel branch (trig would not be mirrorable)"
    r = (F(a[0] + F((bb[0] - a[0]) * t)),
         F(a[1] + F((bb[1] - a[1]) * t)),
         F(a[2] + F((bb[2] - a[2]) * t)),
         F(a[3] + F((bb[3] - a[3]) * t)))
    return quat_normalize(r)


def v3_norm(v):
    # Blood v3_norm: l = sqrt(dot(v,v)); if l <= 0 -> zero; else v * (1/l)
    # (reciprocal MULTIPLY - mirrors math3d exactly).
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


def mat4_axpy(acc, w, b):
    # Blood gt_mat4_axpy: acc.m[k] = acc.m[k] + w * b.m[k], k ascending.
    out = []
    for k in range(16):
        out.append(F(acc[k] + F(w * b[k])))
    return out


def blend_weights(w, bones, joints):
    # Blood gt_blend_weights + the caller's sum guard: sum = ((w0+w1)+w2)+w3;
    # sum <= 0 -> IDENTITY fallback; else normalize per component and
    # accumulate nonzero slots 0..3 into a zero matrix via axpy.
    sumw = F(F(F(w[0] + w[1]) + w[2]) + w[3])
    if sumw <= F(0):
        return mat4_identity()
    n = [F(w[i] / sumw) for i in range(4)]
    acc = [F(0)] * 16
    for s in range(4):
        if n[s] != F(0):
            acc = mat4_axpy(acc, n[s], bones[joints[s]])
    return acc


def skin_vert(blend, pos, nrm):
    # Blood gt_bake_skinned per-vertex path.
    p = mat4_xform_affine(blend, pos)
    nn = v3_norm((F(F(F(blend[0] * nrm[0]) + F(blend[4] * nrm[1])) + F(blend[8] * nrm[2])),
                  F(F(F(blend[1] * nrm[0]) + F(blend[5] * nrm[1])) + F(blend[9] * nrm[2])),
                  F(F(F(blend[2] * nrm[0]) + F(blend[6] * nrm[1])) + F(blend[10] * nrm[2]))))
    return p, nn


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


def pack_u8_stream(vs):
    return b"".join(struct.pack("<B", v) for v in vs)


# --------------------------------------------------------------------------
# Scene A: the arm (SKA / GD3).
# --------------------------------------------------------------------------
# Nodes (SOURCE order - deliberately NOT BFS order):
#   0 JointA   translation [0,0,0], children [1]
#   1 JointB   translation [1,0,0]
#   2 MeshRoot mesh 0, skin 0, children [0]
# Scene root: [2]. BFS output: MeshRoot=0, JointA=1, JointB=2.
# Skin joints source [0,1] -> OUTPUT [1,2] (visible remap).
# Mesh: 6-vertex bar along +X (two quads, y in [-0.15, 0.15]); normals +Z;
#   v0,v1 -> joint slot 0 (JointA), v2..v5 -> joint slot 1 (JointB);
#   all weights (1,0,0,0) rigid.
# Animation: sampler 0 times [0,1], VEC4 quats identity -> Rz(+90deg);
#   channel -> node 0 (JointA), path rotation. LINEAR.
# IBMT: ibm[0] = I (JointA bind world), ibm[1] = T(-1,0,0) (JointB bind).

ARM_POS = [(0.0, -0.15, 0.0), (0.0, 0.15, 0.0),
           (1.0, -0.15, 0.0), (1.0, 0.15, 0.0),
           (2.0, -0.15, 0.0), (2.0, 0.15, 0.0)]
ARM_NRM = [(0.0, 0.0, 1.0)] * 6
ARM_UV = [(0.0, 0.5), (0.0, 0.5), (0.5, 0.5), (0.5, 0.5), (1.0, 0.5), (1.0, 0.5)]
ARM_JOINTS = [(0, 0, 0, 0), (0, 0, 0, 0), (1, 0, 0, 0), (1, 0, 0, 0), (1, 0, 0, 0), (1, 0, 0, 0)]
ARM_WEIGHTS = [(1.0, 0.0, 0.0, 0.0)] * 6
ARM_IDX = [0, 2, 3, 0, 3, 1, 2, 4, 5, 2, 5, 3]
ARM_Q90 = (0.0, 0.0, math.sin(math.pi / 4.0), math.cos(math.pi / 4.0))  # Rz(+90deg)


def arm_scene(joints=None, weights=None, times=None, quats=None):
    """Build (jobj, chunks). chunks[i] is bufferView i's raw bytes."""
    pos_c = pack_f32_triples(ARM_POS)
    nrm_c = pack_f32_triples(ARM_NRM)
    uv_c = pack_f32_pairs(ARM_UV)
    jnt_c = pack_u8_stream([c for j in (joints or ARM_JOINTS) for c in j])
    wgt_c = pack_f32_stream([c for w in (weights or ARM_WEIGHTS) for c in w])
    idx_c = pack_u16_stream(ARM_IDX)
    tim_c = pack_f32_stream(times or [0.0, 1.0])
    qua_c = pack_f32_stream([c for q in (quats or [quat_identity_d(), ARM_Q90]) for c in q])
    ibm_c = pack_f32_stream(IBMT_ARM)
    chunks = [pos_c, nrm_c, uv_c, jnt_c, wgt_c, idx_c, tim_c, qua_c, ibm_c]
    off = 0
    bvs = []
    for c in chunks:
        bvs.append({"buffer": 0, "byteOffset": off, "byteLength": len(c)})
        off += len(c)
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-skin-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [2]}],
        "nodes": [
            {"name": "JointA", "translation": [0.0, 0.0, 0.0], "children": [1]},
            {"name": "JointB", "translation": [1.0, 0.0, 0.0]},
            {"name": "MeshRoot", "mesh": 0, "skin": 0, "children": [0]},
        ],
        "meshes": [{
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2,
                               "JOINTS_0": 3, "WEIGHTS_0": 4},
                "indices": 5,
                "mode": 0,
                "material": 0,
            }],
        }],
        "materials": [{
            "name": "ArmMat",
            "pbrMetallicRoughness": {"baseColorFactor": [0.9, 0.5, 0.1, 1.0],
                                     "metallicFactor": 0.0, "roughnessFactor": 0.8},
        }],
        "skins": [{
            "name": "ArmSkin",
            "joints": [0, 1],
            "inverseBindMatrices": 8,
            "skeleton": 0,
        }],
        "animations": [{
            "name": "Swing",
            "samplers": [{"input": 6, "output": 7, "interpolation": "LINEAR"}],
            "channels": [{"sampler": 0, "target": {"node": 0, "path": "rotation"}}],
        }],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 6, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5126, "count": 6, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": 6, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5121, "count": 6, "type": "VEC4"},
            {"bufferView": 4, "componentType": 5126, "count": 6, "type": "VEC4"},
            {"bufferView": 5, "componentType": 5123, "count": 12, "type": "SCALAR"},
            {"bufferView": 6, "componentType": 5126, "count": 2, "type": "SCALAR"},
            {"bufferView": 7, "componentType": 5126, "count": 2, "type": "VEC4"},
            {"bufferView": 8, "componentType": 5126, "count": 2, "type": "MAT4"},
        ],
        "buffers": [{"byteLength": off}],
        "bufferViews": bvs,
    }
    return jobj, chunks


def quat_identity_d():
    return (0.0, 0.0, 0.0, 1.0)


# IBMT for the arm: ibm[0] = I (JointA bind world), ibm[1] = T(-1,0,0)
# (JointB bind world T(1,0,0) inverted). Column-major floats.
IBMT_ARM = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1,
            1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -1, 0, 0, 1]


def arm_bind_worlds():
    """Bind-pose joint worlds (static TRS composition, mirrored)."""
    # MeshRoot static local = identity (no TRS fields).
    w_root = mat4_identity()
    # JointA static local = T(0)*R(id)*S(1).
    lm_a = mat4_mul(mat4_mul(mat4_translate((F(0), F(0), F(0))),
                             quat_to_mat4(quat_identity())),
                    mat4_scale((F(1), F(1), F(1))))
    w_a = mat4_mul(w_root, lm_a)
    # JointB static local = T(1,0,0)*R(id)*S(1).
    lm_b = mat4_mul(mat4_mul(mat4_translate((F(1), F(0), F(0))),
                             quat_to_mat4(quat_identity())),
                    mat4_scale((F(1), F(1), F(1))))
    w_b = mat4_mul(w_a, lm_b)
    return w_a, w_b


def arm_oracle():
    """Compute the arm's pinned oracle values (all numpy f32)."""
    ibm = [IBMT_ARM[0:16], IBMT_ARM[16:32]]
    ibm_m = [[F(v) for v in ibm[0]], [F(v) for v in ibm[1]]]
    w_a0, w_b0 = arm_bind_worlds()
    bone0_bind = mat4_mul(w_a0, ibm_m[0])
    bone1_bind = mat4_mul(w_b0, ibm_m[1])

    # t=0: q = normalize(identity key) = identity (u==0 fast path).
    q0 = quat_normalize(quat_identity())
    lm_a0 = mat4_mul(mat4_mul(mat4_translate((F(0), F(0), F(0))),
                              quat_to_mat4(q0)),
                     mat4_scale((F(1), F(1), F(1))))
    w_a_t0 = mat4_mul(mat4_identity(), lm_a0)
    lm_b_static = mat4_mul(mat4_mul(mat4_translate((F(1), F(0), F(0))),
                                    quat_to_mat4(quat_identity())),
                           mat4_scale((F(1), F(1), F(1))))
    w_b_t0 = mat4_mul(w_a_t0, lm_b_static)
    bone0_t0 = mat4_mul(w_a_t0, ibm_m[0])
    bone1_t0 = mat4_mul(w_b_t0, ibm_m[1])

    # t=1: q = normalize(Rz90 key) (endpoint clamp, u==0 fast path).
    q1 = quat_normalize((F(ARM_Q90[0]), F(ARM_Q90[1]), F(ARM_Q90[2]), F(ARM_Q90[3])))
    lm_a1 = mat4_mul(mat4_mul(mat4_translate((F(0), F(0), F(0))),
                              quat_to_mat4(q1)),
                     mat4_scale((F(1), F(1), F(1))))
    w_a_t1 = mat4_mul(mat4_identity(), lm_a1)
    w_b_t1 = mat4_mul(w_a_t1, lm_b_static)
    bone0_t1 = mat4_mul(w_a_t1, ibm_m[0])
    bone1_t1 = mat4_mul(w_b_t1, ibm_m[1])

    def bake(bones, joints, weights, pos, nrm):
        blend = blend_weights(weights, bones, joints)
        return skin_vert(blend, pos, nrm)

    t0_pos = []
    t0_nrm = []
    t1_pos = []
    t1_nrm = []
    for i in range(6):
        p = (F(ARM_POS[i][0]), F(ARM_POS[i][1]), F(ARM_POS[i][2]))
        n = (F(ARM_NRM[i][0]), F(ARM_NRM[i][1]), F(ARM_NRM[i][2]))
        j = [ARM_JOINTS[i][0], ARM_JOINTS[i][1], ARM_JOINTS[i][2], ARM_JOINTS[i][3]]
        w = [F(ARM_WEIGHTS[i][0]), F(ARM_WEIGHTS[i][1]), F(ARM_WEIGHTS[i][2]), F(ARM_WEIGHTS[i][3])]
        p0, n0 = bake([bone0_t0, bone1_t0], j, w, p, n)
        p1, n1 = bake([bone0_t1, bone1_t1], j, w, p, n)
        t0_pos.append(p0)
        t0_nrm.append(n0)
        t1_pos.append(p1)
        t1_nrm.append(n1)
    # Idealized mid-time tip center (tolerance witness only - the interior
    # sample crosses the trig slerp branch, which is NOT libm-mirrorable).
    mid_ideal = (f32_of(2.0 * math.cos(math.pi / 4.0)),
                 f32_of(2.0 * math.sin(math.pi / 4.0)), 0.0)
    return {
        "ibm": ibm_m,
        "bone_bind": (bone0_bind, bone1_bind),
        "t0_pos": t0_pos, "t0_nrm": t0_nrm,
        "t1_pos": t1_pos, "t1_nrm": t1_nrm,
        "mid_ideal": mid_ideal,
    }


# --------------------------------------------------------------------------
# Scene B: the LBS blend case (SKL).
# --------------------------------------------------------------------------
# Same topology as the arm, but:
#   - 5 vertices: quad v0..v3 + an index-unreferenced v4 (zero weights).
#   - quad weights (0.3, 0.6, 0, 0) across joints (0, 1) - NOT summing to 1,
#     so normalization is load-bearing (mutation teeth).
#   - two rotation samplers: JointA identity -> Rz(+2deg), JointB identity
#     -> Rz(-3deg). Half-angles 1deg / 1.5deg keep BOTH slerps in the
#     near-parallel (trig-free) branch at every pinned time.

LBS_POS = [(0.0, -0.2, 0.0), (0.0, 0.2, 0.0),
           (1.0, -0.2, 0.0), (1.0, 0.2, 0.0),
           (0.5, 0.0, 0.0)]
LBS_NRM = [(0.0, 0.0, 1.0)] * 5
LBS_UV = [(0.0, 0.0), (0.0, 1.0), (1.0, 0.0), (1.0, 1.0), (0.5, 0.5)]
LBS_JOINTS = [(0, 1, 0, 0)] * 4 + [(0, 0, 0, 0)]
LBS_WEIGHTS = [(0.3, 0.6, 0.0, 0.0)] * 4 + [(0.0, 0.0, 0.0, 0.0)]
# The zero-weight outlier v4 needs a triangle reference or the chunker drops
# it (vertices enter the mesh via triangle references only). A degenerate
# (4,4,4) sliver renders nothing but keeps v4 in the output mesh.
LBS_IDX = [0, 2, 3, 0, 3, 1, 4, 4, 4]
LBS_QA1 = (0.0, 0.0, math.sin(math.radians(1.0)), math.cos(math.radians(1.0)))    # Rz(+2deg)
LBS_QB1 = (0.0, 0.0, -math.sin(math.radians(1.5)), math.cos(math.radians(1.5)))   # Rz(-3deg)


def lbs_scene():
    pos_c = pack_f32_triples(LBS_POS)
    nrm_c = pack_f32_triples(LBS_NRM)
    uv_c = pack_f32_pairs(LBS_UV)
    jnt_c = pack_u8_stream([c for j in LBS_JOINTS for c in j])
    wgt_c = pack_f32_stream([c for w in LBS_WEIGHTS for c in w])
    idx_c = pack_u16_stream(LBS_IDX)
    tim_c = pack_f32_stream([0.0, 1.0])
    qa_c = pack_f32_stream([c for q in [quat_identity_d(), LBS_QA1] for c in q])
    qb_c = pack_f32_stream([c for q in [quat_identity_d(), LBS_QB1] for c in q])
    ibm_c = pack_f32_stream(IBMT_ARM)
    chunks = [pos_c, nrm_c, uv_c, jnt_c, wgt_c, idx_c, tim_c, qa_c, qb_c, ibm_c]
    off = 0
    bvs = []
    for c in chunks:
        bvs.append({"buffer": 0, "byteOffset": off, "byteLength": len(c)})
        off += len(c)
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-skin-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [2]}],
        "nodes": [
            {"name": "JntA", "translation": [0.0, 0.0, 0.0], "children": [1]},
            {"name": "JntB", "translation": [1.0, 0.0, 0.0]},
            {"name": "MeshRoot", "mesh": 0, "skin": 0, "children": [0]},
        ],
        "meshes": [{
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2,
                               "JOINTS_0": 3, "WEIGHTS_0": 4},
                "indices": 5,
                "mode": 0,
                "material": 0,
            }],
        }],
        "materials": [{
            "name": "LbsMat",
            "pbrMetallicRoughness": {"baseColorFactor": [0.2, 0.6, 0.9, 1.0],
                                     "metallicFactor": 0.0, "roughnessFactor": 0.8},
        }],
        "skins": [{
            "name": "LbsSkin",
            "joints": [0, 1],
            "inverseBindMatrices": 9,
            "skeleton": 0,
        }],
        "animations": [{
            "name": "Flex",
            "samplers": [
                {"input": 6, "output": 7, "interpolation": "LINEAR"},
                {"input": 6, "output": 8, "interpolation": "LINEAR"},
            ],
            "channels": [
                {"sampler": 0, "target": {"node": 0, "path": "rotation"}},
                {"sampler": 1, "target": {"node": 1, "path": "rotation"}},
            ],
        }],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 5, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5126, "count": 5, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": 5, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5121, "count": 5, "type": "VEC4"},
            {"bufferView": 4, "componentType": 5126, "count": 5, "type": "VEC4"},
            {"bufferView": 5, "componentType": 5123, "count": len(LBS_IDX), "type": "SCALAR"},
            {"bufferView": 6, "componentType": 5126, "count": 2, "type": "SCALAR"},
            {"bufferView": 7, "componentType": 5126, "count": 2, "type": "VEC4"},
            {"bufferView": 8, "componentType": 5126, "count": 2, "type": "VEC4"},
            {"bufferView": 9, "componentType": 5126, "count": 2, "type": "MAT4"},
        ],
        "buffers": [{"byteLength": off}],
        "bufferViews": bvs,
    }
    return jobj, chunks


def lbs_oracle():
    """Compute the LBS asset's pinned oracle values at t=0, 0.5, 1."""
    ibm_m = [[F(v) for v in IBMT_ARM[0:16]], [F(v) for v in IBMT_ARM[16:32]]]
    lm_b_static_base = mat4_translate((F(1), F(0), F(0)))
    r_id = quat_to_mat4(quat_identity())
    s_one = mat4_scale((F(1), F(1), F(1)))
    t_zero = mat4_translate((F(0), F(0), F(0)))

    qa_key1 = (F(LBS_QA1[0]), F(LBS_QA1[1]), F(LBS_QA1[2]), F(LBS_QA1[3]))
    qb_key1 = (F(LBS_QB1[0]), F(LBS_QB1[1]), F(LBS_QB1[2]), F(LBS_QB1[3]))
    qa_id = quat_normalize(quat_identity())
    qb_id = quat_normalize(quat_identity())
    qa_k1 = quat_normalize(qa_key1)
    qb_k1 = quat_normalize(qb_key1)

    def pose_at(qa, qb):
        lm_a = mat4_mul(mat4_mul(t_zero, quat_to_mat4(qa)), s_one)
        w_a = mat4_mul(mat4_identity(), lm_a)
        lm_b = mat4_mul(mat4_mul(lm_b_static_base, quat_to_mat4(qb)), s_one)
        w_b = mat4_mul(w_a, lm_b)
        bone0 = mat4_mul(w_a, ibm_m[0])
        bone1 = mat4_mul(w_b, ibm_m[1])
        return [bone0, bone1]

    bones_t0 = pose_at(qa_id, qb_id)
    # t=0.5: u = 0.5 exact (times [0,1]); both slerps take the linear branch.
    qa_mid = slerp_linear(qa_id, qa_k1, F(0.5))
    qb_mid = slerp_linear(qb_id, qb_k1, F(0.5))
    bones_t05 = pose_at(qa_mid, qb_mid)
    # t=1: endpoint clamp -> normalize(key1) (u==0 fast path, no trig).
    bones_t1 = pose_at(qa_k1, qb_k1)

    out = {}
    for tag, bones in (("t0", bones_t0), ("t05", bones_t05), ("t1", bones_t1)):
        ps = []
        ns = []
        for i in range(5):
            p = (F(LBS_POS[i][0]), F(LBS_POS[i][1]), F(LBS_POS[i][2]))
            n = (F(LBS_NRM[i][0]), F(LBS_NRM[i][1]), F(LBS_NRM[i][2]))
            j = [LBS_JOINTS[i][0], LBS_JOINTS[i][1], LBS_JOINTS[i][2], LBS_JOINTS[i][3]]
            w = [F(LBS_WEIGHTS[i][0]), F(LBS_WEIGHTS[i][1]), F(LBS_WEIGHTS[i][2]), F(LBS_WEIGHTS[i][3])]
            pp, nn = skin_vert(blend_weights(w, bones, j), p, n)
            ps.append(pp)
            ns.append(nn)
        out[tag + "_pos"] = ps
        out[tag + "_nrm"] = ns
    return out


# --------------------------------------------------------------------------
# Rejection battery mutations (fail-closed codes).
# --------------------------------------------------------------------------

def rj_arm(mut):
    """Apply a JSON-level mutation to the arm scene; return packed GLB."""
    jobj, chunks = arm_scene()
    mut(jobj, chunks)
    return glb_pack(jobj, b"".join(chunks))


def build_rejections():
    cases = []  # (name, code, bytes)

    def add(name, code, jobj_mut, chunk_mut=None):
        def mut(j, c):
            jobj_mut(j)
            if chunk_mut is not None:
                chunk_mut(c)
        cases.append((name, code, rj_arm(mut)))

    # --- animation domain (GLTF_E_ANIMATION = 29) ---
    add("anm_cubicspline", E_ANIMATION,
        lambda j: j["animations"][0]["samplers"][0].__setitem__("interpolation", "CUBICSPLINE"))
    add("anm_bad_interp_type", E_ANIMATION,
        lambda j: j["animations"][0]["samplers"][0].__setitem__("interpolation", 5))
    add("anm_bad_path", E_ANIMATION,
        lambda j: j["animations"][0]["channels"][0]["target"].__setitem__("path", "FOO"))
    add("anm_weights_path", E_ANIMATION,
        lambda j: j["animations"][0]["channels"][0]["target"].__setitem__("path", "weights"))
    add("anm_sampler_oor", E_ANIMATION,
        lambda j: j["animations"][0]["channels"][0].__setitem__("sampler", 5))
    add("anm_sampler_missing", E_ANIMATION,
        lambda j: j["animations"][0]["channels"][0].pop("sampler"))
    add("anm_node_oor", E_ANIMATION,
        lambda j: j["animations"][0]["channels"][0]["target"].__setitem__("node", 9))
    add("anm_input_vec3", E_ANIMATION,
        lambda j: j["accessors"][6].__setitem__("type", "VEC3"))
    add("anm_output_dim_rot", E_ANIMATION,
        lambda j: j["accessors"][7].__setitem__("type", "VEC3"))
    add("anm_nonmonotonic", E_ANIMATION,
        lambda j: None,
        lambda c: c.__setitem__(6, pack_f32_stream([1.0, 0.0])))
    add("anm_count_mismatch", E_ANIMATION,
        lambda j: j["accessors"][7].__setitem__("count", 3))
    add("anm_nan_time", E_ANIMATION,
        lambda j: None,
        lambda c: c.__setitem__(6, pack_f32_stream([float("nan"), 1.0])))

    # --- skin domain (GLTF_E_SKIN = 18) ---
    add("skn_ibm_count", E_SKIN,
        lambda j: j["accessors"][8].__setitem__("count", 1))
    add("skn_joint_value_oor", E_SKIN,
        lambda j: None,
        lambda c: c.__setitem__(3, pack_u8_stream(
            [x for i, jn in enumerate(ARM_JOINTS) for x in
             ([5, 0, 0, 0] if i == 2 else list(jn))])))
    add("skn_missing_joints_attr", E_SKIN,
        lambda j: j["meshes"][0]["primitives"][0]["attributes"].pop("JOINTS_0"))
    add("skn_empty_joints", E_SKIN,
        lambda j: j["skins"][0].__setitem__("joints", []))
    add("skn_unreachable_joint", E_SKIN,
        lambda j: (j["nodes"].append({"name": "Orphan"}),
                   j["skins"][0].__setitem__("joints", [0, 1, 3])))
    add("skn_ibm_vec4", E_SKIN,
        lambda j: j["accessors"][8].__setitem__("type", "VEC4"))
    add("skn_node_weights", E_SKIN,
        lambda j: j["nodes"][2].__setitem__("weights", [0.0]))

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


def flatten_pos(ps):
    out = []
    for p in ps:
        out.extend([p[0], p[1], p[2]])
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


def main():
    arm = arm_oracle()
    lbs = lbs_oracle()
    rejections = build_rejections()
    arm_perm = first_appearance_perm(ARM_IDX)
    lbs_perm = first_appearance_perm(LBS_IDX)
    assert len(arm_perm) == 6 and len(lbs_perm) == 5

    # Sanity: bind-pose identity must come out EXACT for the arm (dyadic
    # weights/matrices) - a mismatch here means the mirror drifted from the
    # kernel and every pin below would be wrong. Compare against the f32
    # PACKED source values (the GLB carries those exact bits).
    for i in range(6):
        for k in range(3):
            assert float(arm["t0_pos"][i][k]) == f32_of(ARM_POS[i][k]), \
                "bind-pose identity broke at vert %d comp %d" % (i, k)
    # The LBS t=0 blend diagonal must NOT be assumed 1.0 (non-dyadic
    # weights) - the oracle pins whatever the kernel produces.

    # ---------------- runtime test data ----------------
    rt = []
    rt.append("// --------------------------------------------------------------------")
    rt.append("// GENERATED FILE - DO NOT EDIT BY HAND.")
    rt.append("// Regenerate: gen-skin-oracle.py from the gltf-demo experiment package (run from repo root)")
    rt.append("//")
    rt.append("// Oracle constants for the glTF skin+animation tests in")
    rt.append("// runtime/gltf_import_tests.blood (Arc A deepening part 2). The arm")
    rt.append("// asset witnesses rigid single-joint skinning + bind-pose identity;")
    rt.append("// the LBS asset witnesses two-joint blending with load-bearing")
    rt.append("// weight normalization (numpy f32 mirror, trig-free branches only).")
    rt.append("// --------------------------------------------------------------------")
    rt.append("")
    rt.append("namespace niubee.runtime")
    rt.append("")

    ska_glb = glb_pack(arm_scene()[0], b"".join(arm_scene()[1]))
    skl_glb = glb_pack(lbs_scene()[0], b"".join(lbs_scene()[1]))
    rt.append(emit_bytes("SKA_ARM_GLB", ska_glb))
    rt.append("")
    rt.append("// Arm shape witnesses.")
    rt.append("pub const SKA_NODE_N: u64 = 3u64")
    rt.append("pub const SKA_MESHREC_N: u64 = 1u64")
    rt.append("pub const SKA_JOINT_N: u64 = 2u64")
    rt.append("pub const SKA_ANIM_N: u64 = 1u64")
    rt.append("pub const SKA_VERT_N: u64 = 6u64")
    rt.append("pub const SKA_DURATION: f32 = %s" % lit_f32(1.0))
    rt.append("")
    rt.append("// SOURCE joint indices [0,1] remap to OUTPUT [1,2] (shuffled node")
    rt.append("// declaration order proves the remap; skeleton src 0 -> out 1).")
    rt.append(emit_u64("SKA_JOINTS_OUT", [1, 2]))
    rt.append("pub const SKA_SKELETON_OUT: i64 = 1i64")
    rt.append("")
    rt.append("// IBMT (column-major): ibm[0] = I, ibm[1] = T(-1,0,0).")
    rt.append(emit_f32("SKA_IBMT", [float(v) for v in IBMT_ARM], per_line=16))
    rt.append("")
    rt.append("// Local/bind geometry (also the EXACT t=0 skinned output).")
    # Streams are in POST-CHUNK order (triangle first-appearance permutation
    # of the POSITION table - the chunker reorders vertices by reference
    # order, so every expected stream carries the same permutation).
    rt.append(emit_f32("SKA_POS", perm_stream([c for p in ARM_POS for c in p], 3, arm_perm)))
    rt.append(emit_f32("SKA_NRM", perm_stream([c for n in ARM_NRM for c in n], 3, arm_perm)))
    rt.append(emit_f32("SKA_UV", perm_stream([c for u in ARM_UV for c in u], 2, arm_perm)))
    rt.append(emit_u64("SKA_SV_JOINTS", perm_stream([c for j in ARM_JOINTS for c in j], 4, arm_perm)))
    rt.append(emit_f32("SKA_SV_WEIGHTS", perm_stream([c for w in ARM_WEIGHTS for c in w], 4, arm_perm)))
    rt.append("")
    rt.append("// t=1 oracle (endpoint clamp, trig-free): all six skinned positions.")
    rt.append(emit_f32("SKA_T1_POS", perm_stream(flatten_pos(arm["t1_pos"]), 3, arm_perm)))
    rt.append(emit_f32("SKA_T1_NRM", perm_stream(flatten_pos(arm["t1_nrm"]), 3, arm_perm)))
    rt.append("")
    rt.append("// Idealized 45-degree tip center (TOLERANCE witness only - the")
    rt.append("// interior sample crosses the trig slerp branch).")
    rt.append("pub const SKA_MID_IDEAL: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(arm["mid_ideal"][0]), lit_f32(arm["mid_ideal"][1]), lit_f32(arm["mid_ideal"][2])))
    rt.append("")

    rt.append("// LBS asset: 5 verts (quad + zero-weight outlier), weights")
    rt.append("// (0.3, 0.6, 0, 0) - normalization is LOAD-BEARING.")
    skl = glb_pack(lbs_scene()[0], b"".join(lbs_scene()[1]))
    rt.append(emit_bytes("SKL_LBS_GLB", skl))
    rt.append("")
    rt.append("pub const SKL_NODE_N: u64 = 3u64")
    rt.append("pub const SKL_VERT_N: u64 = 5u64")
    rt.append("pub const SKL_ANIM_N: u64 = 1u64")
    rt.append("pub const SKL_SAMPLER_N: u64 = 2u64")
    rt.append("pub const SKL_CHANNEL_N: u64 = 2u64")
    rt.append("")
    rt.append(emit_f32("SKL_POS", perm_stream([c for p in LBS_POS for c in p], 3, lbs_perm)))
    rt.append(emit_f32("SKL_NRM", perm_stream([c for n in LBS_NRM for c in n], 3, lbs_perm)))
    rt.append(emit_u64("SKL_SV_JOINTS", perm_stream([c for j in LBS_JOINTS for c in j], 4, lbs_perm)))
    rt.append(emit_f32("SKL_SV_WEIGHTS", perm_stream([c for w in LBS_WEIGHTS for c in w], 4, lbs_perm)))
    rt.append("")
    for tag in ("t0", "t05", "t1"):
        rt.append("// LBS oracle @ t=%s (positions then normals)." % tag)
        rt.append(emit_f32("SKL_%s_POS" % tag.upper(), perm_stream(flatten_pos(lbs[tag + "_pos"]), 3, lbs_perm)))
        rt.append(emit_f32("SKL_%s_NRM" % tag.upper(), perm_stream(flatten_pos(lbs[tag + "_nrm"]), 3, lbs_perm)))
        rt.append("")

    rt.append("// Rejection battery: malformed animation structures (code 29)")
    rt.append("// + malformed skin structures (code 18). Fail-closed with empty")
    rt.append("// payloads (the shared battery helper asserts this).")
    rt.append("")
    for i, (name, code, data) in enumerate(rejections):
        rt.append('pub const SKR%d_NAME: str = "%s"' % (i, name))
        rt.append("pub const SKR%d_CODE: u64 = %du64" % (i, code))
        rt.append(emit_bytes("SKR%d_BYTES" % i, data))
        rt.append("")

    with open(OUT_RUNTIME, "w") as f:
        f.write("\n".join(rt) + "\n")

    # ---------------- demo data ----------------
    dm = []
    dm.append("// --------------------------------------------------------------------")
    dm.append("// GENERATED FILE - DO NOT EDIT BY HAND.")
    dm.append("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-skin-oracle.py")
    dm.append("//")
    dm.append("// Demo asset for the skin+animation witnesses (GD3 scene): the arm")
    dm.append("// GLB (two-bone chain, rigid single-joint weights, one rotation")
    dm.append("// channel) plus its pinned probe constants. The t=1 tip positions")
    dm.append("// are numpy-f32 oracle values (trig-free endpoint path).")
    dm.append("// --------------------------------------------------------------------")
    dm.append("")
    dm.append("namespace gltf.demo")
    dm.append("")
    dm.append(emit_bytes("GD3_SCENE_GLB", ska_glb))
    dm.append("")
    dm.append("pub const GD3_NODE_N: u64 = 3u64")
    dm.append("pub const GD3_MESHREC_N: u64 = 1u64")
    dm.append("pub const GD3_SKIN_N: u64 = 1u64")
    dm.append("pub const GD3_ANIM_N: u64 = 1u64")
    dm.append("pub const GD3_DUR: f32 = %s" % lit_f32(1.0))
    dm.append("")
    dm.append("// Bind/t=0 tip corners (EXACT - bind-pose identity).")
    dm.append("pub const GD3_TIP0_LO: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(2.0), lit_f32(-0.15), lit_f32(0.0)))
    dm.append("pub const GD3_TIP0_HI: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(2.0), lit_f32(0.15), lit_f32(0.0)))
    dm.append("// t=1 tip corners (numpy f32 oracle, element-wise exact).")
    dm.append("pub const GD3_TIP1_LO: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(arm["t1_pos"][4][0]), lit_f32(arm["t1_pos"][4][1]), lit_f32(arm["t1_pos"][4][2])))
    dm.append("pub const GD3_TIP1_HI: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(arm["t1_pos"][5][0]), lit_f32(arm["t1_pos"][5][1]), lit_f32(arm["t1_pos"][5][2])))
    dm.append("// Idealized 45-degree tip center (TOLERANCE ink probe only).")
    dm.append("pub const GD3_MID_IDEAL: [f32; 3] = [%s, %s, %s]" %
              (lit_f32(arm["mid_ideal"][0]), lit_f32(arm["mid_ideal"][1]), lit_f32(arm["mid_ideal"][2])))
    dm.append("")

    with open(OUT_DEMO, "w") as f:
        f.write("\n".join(dm) + "\n")

    print("wrote %s (%d rejection cases)" % (OUT_RUNTIME, len(rejections)))
    print("wrote %s" % OUT_DEMO)
    print("arm t1 tip lo:", arm["t1_pos"][4])
    print("lbs t05 v0 pos:", lbs["t05_pos"][0])


if __name__ == "__main__":
    main()
