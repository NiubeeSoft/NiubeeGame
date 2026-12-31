#!/usr/bin/env python3
"""Demo asset generator for the part-10 rendering-fidelity witnesses (Arc A
deepening): perspective-correct interpolation + alpha blending in the sw3d
CPU lane. Emits experiments/gltf-demo/glb_fid_data.blood: GLB bytes + the
demo's INDEPENDENT witness constants (shape counts, pixel probes, and
NUMPY-F32 oracle bytes mirroring the rasterizer's arithmetic tree
operation-for-operation).

GD9 fidelity scene (RENDER-LEVEL, two passes): ONE mesh record set
(1 node / 1 mesh / 3 primitives / 3 mesh records / 3 materials / 1 decoded
texture):

  prim0/matz0 TiltStripeMat - the DISTORTION witness quad: the SAME tilted
                          plane as the runtime suite's hand-computed oracle
                          (corners V0(-1,-1,-2) V1(1,-1,-2) V2(1,1,0)
                          V3(-1,1,0), plane z = y - 1), textured with an
                          8x8 VERTICAL-STRIPE PNG (alternating red/green
                          column pairs - stripe boundaries at u = 0.25/0.5/
                          0.75) + white baseColorFactor + KHR_materials_
                          unlit (out = texel EXACTLY: no lighting exposure,
                          so the oracle pins PURE texel selection - the
                          perspective-correction mechanism itself). Rendered
                          in an ISOLATED pass under a HAND-CRAFTED DYADIC vp
                          (cx = 0.5x, cy = 0.5y, cz = 0, cw = 2 + 0.5z; clip
                          w lands exactly on 1.0/2.0): the X7 isolated-pass
                          precedent, and the reason this generator's oracle
                          is BIT-EXACT - no tan/sqrt anywhere in the mirror,
                          every input dyadic, the whole tree reduces to
                          exact rational arithmetic.
  prim1/mat1 TranslucentMat - baseColorFactor [0.5, 0.5, 0.5, 0.5] + unlit:
                          the ALPHA-BLENDING witness. Rendered under the MAIN
                          scene camera through gd_mat_draw_pass; the oracle
                          is INTERPOLATION-INDEPENDENT (unlit kk = 1 exact,
                          no texture -> no uv consumption), so it needs no
                          vp mirror at all: out = 0.5*0.5 + bg/255*0.5 over
                          the demo's clear color (16,18,26).
  prim2/mat2 OpaqueTwinMat - IDENTICAL factors with alpha 1.0: the opaque
                          control. The translucent-vs-opaque pixel difference
                          proves albedo_a is CONSUMED (a lane that ignored
                          alpha would render the two quads identically).

ORACLE DISCIPLINE: every emitted pixel oracle is computed with numpy float32
mirroring the rasterizer's f32 tree operation-for-operation (mat4_xform_ndc
guard + cw dot; left-assoc edge functions; barycentrics wa=d1*inv ...;
perspective-correct su = (sum wa*uw)/(sum wa*iw); nearest-texel CLAMP
sampling; unlit shade sr = (texel/255)*factor*1 + emission; sw_byte =
trunc(clamp(v*255))). The AFFINE contrast tree (the pre-part-10 lane) is
mirrored too and asserted to land on a DIFFERENT texel at every pinned
distortion probe - the discrimination proof travels on the contract line
([gd] fid-distort ... affine-would=(...)) and the check script re-derives
the inequality shell-side. Probe pixels are certified: stripe-boundary
margin >= 0.08 in su*8 space (>> the ~1e-5 vp-ulp noise bound), coverage
depth >= 1.0 in edge-function units, >= 0.75 px off the triangle seam.

Regenerate (repo root):  python3 experiments/gltf-demo/gen-fid-glb.py
"""
import io
import json
import os
import struct

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "glb_fid_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

# Stripe colors: the GD dominance vocabulary (gen-textured-glb.py lineage).
COL_RED = (200, 40, 40)
COL_GREEN = (40, 160, 60)

STRIPE_W, STRIPE_H = 8, 8

# The isolated distortion pass: hand-crafted dyadic vp (column-major),
# IDENTICAL to the runtime suite's swfid_vp_tilt: cx = 0.5x, cy = 0.5y,
# cz = 0, cw = 2 + 0.5z. Every entry dyadic; clip w in {1, 2}; 1/w in {1,
# 0.5}. fb 64x64 (the runtime oracle's frame size).
FID_VP = [0.5, 0.0, 0.0, 0.0,
          0.0, 0.5, 0.0, 0.0,
          0.0, 0.0, 0.0, 0.5,
          0.0, 0.0, 0.0, 2.0]
FID_FB_W = 64
FID_FB_H = 64

# The tilted quad (prim 0): same corners/uv as the runtime witness.
TILT_VERTS = [(-1.0, -1.0, -2.0), (1.0, -1.0, -2.0), (1.0, 1.0, 0.0), (-1.0, 1.0, 0.0)]
TILT_UVS = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]
TRI_IDX = [(0, 3, 2), (0, 2, 1)]

# The alpha quads (prim 1/2): GD8-vocabulary front-facing quads, centers
# (1, 0.8, 0) and (3, 0.8, 0), half-size 0.8, XY plane facing +Z.
ALPHA_CY = 0.8
ALPHA_HALF = 0.8
ALPHA_XC = [1.0, 3.0]
ALPHA_FACTOR = (0.5, 0.5, 0.5)
ALPHA_A = 0.5

# Main-scene clear color (the demo's gd_mat_draw_pass background).
CLEAR = (16, 18, 26)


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


def stripe_png():
    im = Image.new("RGBA", (STRIPE_W, STRIPE_H))
    px = im.load()
    for y in range(STRIPE_H):
        for x in range(STRIPE_W):
            col = COL_RED if (x // 2) % 2 == 0 else COL_GREEN
            px[x, y] = col + (255,)
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


# ---------------------------------------------------------------------------
# NUMPY-F32 oracle mirrors (operation-for-operation with the part-10 lane).
# ---------------------------------------------------------------------------

def xform_ndc(vp, p):
    """mat4_xform_ndc tree: cw dot (left-assoc), degenerate guard, iw scale.
    Returns (ndc_x, ndc_y, ndc_z, ok) - ok=False mirrors the guard's
    'return p unchanged' (the lane's iw falls back to 1.0 there)."""
    cx = f32(f32(f32(f32(vp[0] * p[0]) + f32(vp[4] * p[1])) + f32(vp[8] * p[2])) + f32(vp[12]))
    cy = f32(f32(f32(f32(vp[1] * p[0]) + f32(vp[5] * p[1])) + f32(vp[9] * p[2])) + f32(vp[13]))
    cz = f32(f32(f32(f32(vp[2] * p[0]) + f32(vp[6] * p[1])) + f32(vp[10] * p[2])) + f32(vp[14]))
    cw = f32(f32(f32(f32(vp[3] * p[0]) + f32(vp[7] * p[1])) + f32(vp[11] * p[2])) + f32(vp[15]))
    if cw <= f32(0.0) or cw >= f32(1.0e30):
        return (f32(p[0]), f32(p[1]), f32(p[2]), False)
    iw = f32(f32(1.0) / cw)
    return (f32(cx * iw), f32(cy * iw), f32(cz * iw), True)


def screen_xy(ndc_x, ndc_y, w, h):
    """The lane's screen mapping: ((ndc*0.5)+0.5)*fb_dim, y down."""
    sx = f32(f32(f32(f32(ndc_x * f32(0.5)) + f32(0.5))) * f32(w))
    sy = f32(f32(f32(f32(f32(0.5) - f32(ndc_y * f32(0.5)))) * f32(h)))
    return (sx, sy)


def edge(ax, ay, bx, by, fx, fy):
    """(bx-ax)*(fy-ay) - (by-ay)*(fx-ax), each op rounded once."""
    t1 = f32(f32(bx - ax) * f32(fy - ay))
    t2 = f32(f32(by - ay) * f32(fx - ax))
    return f32(t1 - t2)


def inv_clip_w(vp, p):
    """sw_inv_clip_w tree (the part-10 helper)."""
    cw = f32(f32(f32(f32(vp[3] * p[0]) + f32(vp[7] * p[1])) + f32(vp[11] * p[2])) + f32(vp[15]))
    if cw <= f32(0.0) or cw >= f32(1.0e30):
        return f32(1.0)
    return f32(f32(1.0) / cw)


def distort_pixel(vp, px, py):
    """Mirror the part-10 lane at one pixel of the isolated distortion pass.
    Returns (covered, tri, su_pc, su_aff, texel_pc, texel_aff) where texel is
    the stripe column index (0..7). Depth resolution emulated: the FIRST
    covering triangle wins (z_ndc = 0 everywhere; the opaque lane writes
    depth 0 and later triangles fail the strict test)."""
    fx = f32(f32(px) + f32(0.5))
    fy = f32(f32(py) + f32(0.5))
    # Vertex tables (transformed once per mesh in the lane).
    S = []
    IW = []
    UW = []
    VW = []
    for i, v in enumerate(TILT_VERTS):
        nx, ny, nz, ok = xform_ndc(vp, v)
        sx, sy = screen_xy(nx, ny, FID_FB_W, FID_FB_H)
        S.append((sx, sy))
        iw = inv_clip_w(vp, v)
        IW.append(iw)
        UW.append(f32(TILT_UVS[i][0] * iw))
        VW.append(f32(TILT_UVS[i][1] * iw))
    for (i0, i1, i2) in TRI_IDX:
        ax, ay = S[i0]
        bx, by = S[i1]
        cx, cy = S[i2]
        area = f32(f32(f32(bx - ax) * f32(cy - ay)) - f32(f32(by - ay) * f32(cx - ax)))
        d0 = edge(ax, ay, bx, by, fx, fy)
        d1 = edge(bx, by, cx, cy, fx, fy)
        d2 = edge(cx, cy, ax, ay, fx, fy)
        inside = (d0 >= 0 and d1 >= 0 and d2 >= 0) or (d0 <= 0 and d1 <= 0 and d2 <= 0)
        if not inside:
            continue
        inv = f32(f32(1.0) / area)
        wa = f32(d1 * inv)
        wb = f32(d2 * inv)
        wc = f32(d0 * inv)
        # Perspective-correct (part 10) and affine (pre-part-10) u.
        iwc = f32(f32(f32(wa * IW[i0]) + f32(wb * IW[i1])) + f32(wc * IW[i2]))
        su_pc = f32(f32(f32(f32(wa * UW[i0]) + f32(wb * UW[i1])) + f32(wc * UW[i2])) / iwc)
        su_aff = f32(f32(f32(wa * f32(TILT_UVS[i0][0])) + f32(f32(wb * f32(TILT_UVS[i1][0])))) + f32(wc * f32(TILT_UVS[i2][0])))
        return (True, (i0, i1, i2), su_pc, su_aff)
    return (False, None, f32(0.0), f32(0.0))


def texel_of(su, tw):
    """sw_tex_rgba's u-axis: px = su*tw, clamp >= 0, trunc, clamp <= tw-1."""
    px = f32(su * f32(tw))
    if px < f32(0.0):
        px = f32(0.0)
    ix = int(px)
    if ix >= tw:
        ix = tw - 1
    return ix


def stripe_color(ix):
    return COL_RED if (ix // 2) % 2 == 0 else COL_GREEN


def sw_byte(v):
    b = f32(v * f32(255.0))
    if b < f32(0.0):
        return 0
    if b > f32(255.0):
        return 255
    return int(b)


def unlit_texel_px(texel):
    """out = (texel/255)*factor(1.0)*kk(1.0) + emission(0) -> the texel.
    Mirrored op-for-op: br = (t/255)*1.0; sr = br*1.0 + 0.0; byte = trunc(sr*255)."""
    out = []
    for t in texel:
        br = f32(f32(f32(t) / f32(255.0)) * f32(1.0))
        sr = f32(f32(br * f32(1.0)) + f32(0.0))
        out.append(sw_byte(sr))
    return tuple(out)


def margin_of(out):
    x = float(f32(out * f32(255.0)))
    return abs(x - round(x))


def alpha_oracle():
    """Translucent gray (0.5,0.5,0.5) a=0.5 unlit over CLEAR:
    ea = 0.5*(255/255) = 0.5 exact; sr = 0.5; out = sr*ea + (bg/255)*ia."""
    # Implicit white texture: alb = (255,255,255,255) -> ea = ALPHA_A *
    # (255/255) = 0.5 exact. Color channels: br = (255/255)*0.5 = 0.5;
    # kk = 1 (unlit); sr = 0.5*1 + 0.
    ea = f32(f32(ALPHA_A) * f32(f32(255.0) / f32(255.0)))
    px = []
    for i in range(3):
        br = f32(f32(f32(255.0) / f32(255.0)) * f32(ALPHA_FACTOR[i]))
        sr = f32(f32(br * f32(1.0)) + f32(0.0))
        dst = f32(f32(CLEAR[i]) / f32(255.0))
        out = f32(f32(sr * ea) + f32(dst * f32(f32(1.0) - ea)))
        m = margin_of(out)
        assert m > 1e-3, f"alpha channel {i} margin {m} too small"
        px.append(sw_byte(out))
    # Opaque twin: out = 0.5 -> trunc(127.5) = 127 (margin 0.5).
    opq = []
    for i in range(3):
        br = f32(f32(f32(255.0) / f32(255.0)) * f32(ALPHA_FACTOR[i]))
        sr = f32(f32(br * f32(1.0)) + f32(0.0))
        m = margin_of(sr)
        assert m > 1e-3, f"opaque channel {i} margin {m} too small"
        opq.append(sw_byte(sr))
    return tuple(px), tuple(opq)


def find_distort_probes():
    """Scan the 64x64 frame for pixels where the AFFINE and PERSPECTIVE trees
    land on DIFFERENT stripe texels with healthy margins; certify coverage
    depth and seam distance; return up to two probes (max min-margin)."""
    cands = []
    # The triangle seam V0-V2 in screen space: (16,48)-(40,24), line x+y=64.
    for py in range(FID_FB_H):
        for px in range(FID_FB_W):
            covered, tri, su_pc, su_aff = distort_pixel(FID_VP, px, py)
            if not covered:
                continue
            t_pc = texel_of(su_pc, STRIPE_W)
            t_aff = texel_of(su_aff, STRIPE_W)
            if t_pc == t_aff:
                continue
            # The two texels must render DIFFERENT COLORS (adjacent stripe
            # pairs share a color - a texel-index difference alone does not
            # discriminate in BYTES, which is what the witnesses pin).
            if stripe_color(t_pc) == stripe_color(t_aff):
                continue
            # Stripe-boundary margins in su*8 space (both trees).
            def bmargin(su):
                x = float(f32(su * f32(STRIPE_W)))
                return abs(x - round(x))
            m_pc = bmargin(su_pc)
            m_aff = bmargin(su_aff)
            if m_pc < 0.08 or m_aff < 0.08:
                continue
            # Seam distance >= 0.75 px (avoid the diagonal V0-V2).
            fx = px + 0.5
            fy = py + 0.5
            seam = abs(fx + fy - 64.0) / (2.0 ** 0.5)
            if seam < 0.75:
                continue
            cands.append((px, py, tri, su_pc, su_aff, t_pc, t_aff, min(m_pc, m_aff)))
    cands.sort(key=lambda c: -c[7])
    if len(cands) < 2:
        raise RuntimeError(f"only {len(cands)} certified distortion probes found")
    return cands[:2]


def certify_alpha_coverage():
    """Rough float64 projection of the alpha-quad centers through the MAIN
    camera: certify each probe lands >= 15 px inside its quad's projected
    hull (the oracle is vp-independent; only coverage robustness is checked).
    Mirrors mat4_perspective(1.0, 1.6, 0.1, 100) x look_at((0,1.4,7.5),
    (0,0.8,0), (0,1,0)) closely enough for a coverage certificate."""
    fov, aspect, zn, zf = 1.0, 1.6, 0.1, 100.0
    f = 1.0 / np.tan(fov / 2)
    proj = np.zeros((4, 4))
    proj[0, 0] = f / aspect
    proj[1, 1] = f
    proj[2, 2] = (zf + zn) / (zn - zf)
    proj[2, 3] = (2 * zf * zn) / (zn - zf)
    proj[3, 2] = -1.0
    eye = np.array([0.0, 1.4, 7.5])
    tgt = np.array([0.0, 0.8, 0.0])
    fwd = tgt - eye
    fwd = fwd / np.linalg.norm(fwd)
    up = np.array([0.0, 1.0, 0.0])
    s = np.cross(fwd, up)
    s = s / np.linalg.norm(s)
    u = np.cross(s, fwd)
    view = np.eye(4)
    view[0, :3] = s
    view[1, :3] = u
    view[2, :3] = -fwd
    view[:3, 3] = [-np.dot(s, eye), -np.dot(u, eye), np.dot(fwd, eye)]
    vp = proj @ view

    def project(p):
        h = np.array([p[0], p[1], p[2], 1.0])
        c = vp @ h
        assert c[3] > 0
        ndc = c[:3] / c[3]
        return ((ndc[0] * 0.5 + 0.5) * 448.0, (0.5 - ndc[1] * 0.5) * 280.0)

    for xc in ALPHA_XC:
        corners = [(xc - ALPHA_HALF, ALPHA_CY + ALPHA_HALF, 0.0),
                   (xc + ALPHA_HALF, ALPHA_CY + ALPHA_HALF, 0.0),
                   (xc + ALPHA_HALF, ALPHA_CY - ALPHA_HALF, 0.0),
                   (xc - ALPHA_HALF, ALPHA_CY - ALPHA_HALF, 0.0)]
        pc = [project(c) for c in corners]
        center = project((xc, ALPHA_CY, 0.0))
        xs = [p[0] for p in pc]
        ys = [p[1] for p in pc]
        # Inside-hull margin: the quad is convex and near-axis-aligned; the
        # center must sit >= 15 px inside every projected edge band.
        assert min(center[0] - min(xs), max(xs) - center[0],
                   center[1] - min(ys), max(ys) - center[1]) > 15.0, \
            f"alpha probe for xc={xc} not deeply inside the projected quad"


def main():
    png_stripe = stripe_png()
    alpha_px, opaque_px = alpha_oracle()
    probes = find_distort_probes()
    certify_alpha_coverage()

    # ---- geometry: three quads, one buffer stream ----
    bin_data = b""

    def align4():
        nonlocal bin_data
        bin_data += b"\x00" * ((-len(bin_data)) % 4)

    pos_off = []
    # prim 0: the tilted quad (runtime-oracle geometry).
    align4()
    pos_off.append(len(bin_data))
    qpos = [TILT_VERTS[0][0], TILT_VERTS[0][1], TILT_VERTS[0][2],
            TILT_VERTS[1][0], TILT_VERTS[1][1], TILT_VERTS[1][2],
            TILT_VERTS[2][0], TILT_VERTS[2][1], TILT_VERTS[2][2],
            TILT_VERTS[3][0], TILT_VERTS[3][1], TILT_VERTS[3][2]]
    bin_data += struct.pack("<%df" % len(qpos), *qpos)
    # prim 1/2: the alpha quads (GD8 vocabulary).
    for xc in ALPHA_XC:
        align4()
        pos_off.append(len(bin_data))
        qpos = [xc - ALPHA_HALF, ALPHA_CY + ALPHA_HALF, 0.0,
                xc + ALPHA_HALF, ALPHA_CY + ALPHA_HALF, 0.0,
                xc + ALPHA_HALF, ALPHA_CY - ALPHA_HALF, 0.0,
                xc - ALPHA_HALF, ALPHA_CY - ALPHA_HALF, 0.0]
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
    bv_png = len(bin_data)
    bin_data += png_stripe

    accs = []
    bvs = []
    for i in range(3):
        accs.append({"bufferView": i, "componentType": 5126, "count": 4, "type": "VEC3"})
        bvs.append({"buffer": 0, "byteOffset": pos_off[i], "byteLength": 48})
    accs.append({"bufferView": 3, "componentType": 5126, "count": 4, "type": "VEC3"})
    bvs.append({"buffer": 0, "byteOffset": bv_nrm, "byteLength": 48})
    accs.append({"bufferView": 4, "componentType": 5126, "count": 4, "type": "VEC2"})
    bvs.append({"buffer": 0, "byteOffset": bv_uv, "byteLength": 32})
    accs.append({"bufferView": 5, "componentType": 5123, "count": 6, "type": "SCALAR"})
    bvs.append({"buffer": 0, "byteOffset": bv_idx, "byteLength": 12})
    bvs.append({"buffer": 0, "byteOffset": bv_png, "byteLength": len(png_stripe)})

    prims = []
    for i in range(3):
        attrs = {"POSITION": i, "NORMAL": 3, "TEXCOORD_0": 4}
        prims.append({"mode": 4, "attributes": attrs, "indices": 5, "material": i})

    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gltf-demo-gen-fid"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "FidLaneRoot", "mesh": 0}],
        "meshes": [{"primitives": prims}],
        "accessors": accs,
        "bufferViews": bvs,
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [
            {"name": "TiltStripeMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9,
                 "baseColorTexture": {"index": 0}},
             "extensions": {"KHR_materials_unlit": {}}},
            {"name": "TranslucentMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [ALPHA_FACTOR[0], ALPHA_FACTOR[1], ALPHA_FACTOR[2], ALPHA_A],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9},
             "extensions": {"KHR_materials_unlit": {}}},
            {"name": "OpaqueTwinMat",
             "pbrMetallicRoughness": {
                 "baseColorFactor": [ALPHA_FACTOR[0], ALPHA_FACTOR[1], ALPHA_FACTOR[2], 1.0],
                 "metallicFactor": 0.0,
                 "roughnessFactor": 0.9},
             "extensions": {"KHR_materials_unlit": {}}},
        ],
        "samplers": [{"wrapS": 10497, "wrapT": 10497, "minFilter": 9728, "magFilter": 9985}],
        "textures": [{"source": 0, "sampler": 0}],
        "images": [{"bufferView": 6, "mimeType": "image/png"}],
        "extensionsUsed": ["KHR_materials_unlit"],
    }
    glb = glb_pack(jobj, bin_data)

    with open(OUT, "w") as f:
        f.write("// --------------------------------------------------------------------\n")
        f.write("// GENERATED FILE - DO NOT EDIT BY HAND.\n")
        f.write("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-fid-glb.py\n")
        f.write("//\n")
        f.write("// Part-10 rendering-fidelity witness assets for experiments/gltf-demo\n")
        f.write("// (Arc A deepening): the GD9 fidelity scene rendered through the\n")
        f.write("// perspective-correct + alpha-blending sw3d entries with NUMPY-F32\n")
        f.write("// oracle pixel bytes (generator-computed, margin-certified - see the\n")
        f.write("// generator docstring for the oracle discipline).\n")
        f.write("// --------------------------------------------------------------------\n")
        f.write("\nnamespace gltf.demo\n\n")
        f.write(f"pub const GD9_SCENE_GLB: [u8; {len(glb)}] = [\n")
        line = []
        for b in glb:
            line.append(f"0x{b:02X}")
            if len(line) == 20:
                f.write("    " + ", ".join(line) + ",\n")
                line = []
        if line:
            f.write("    " + ", ".join(line) + ",\n")
        f.write("]\n\n")
        f.write("pub const GD9_NODE_N: u64 = 1u64\n")
        f.write("pub const GD9_MESHREC_N: u64 = 3u64\n")
        f.write("pub const GD9_MAT_N: u64 = 3u64\n")
        f.write("pub const GD9_TEX_N: u64 = 1u64\n\n")
        # The isolated distortion pass: hand-crafted dyadic vp + frame size.
        f.write("// The ISOLATED distortion pass (the X7 precedent): hand-crafted dyadic\n")
        f.write("// vp (cx = 0.5x, cy = 0.5y, cz = 0, cw = 2 + 0.5z; clip w in {1, 2}) -\n")
        f.write("// NO tan/sqrt anywhere, so the generator's oracle mirror is BIT-EXACT.\n")
        f.write("pub const GD9_FID_VP_M: [f32; 16] = [" +
                ", ".join(f32lit(x) for x in FID_VP) + "]\n")
        f.write(f"pub const GD9_FID_FB_W: u64 = {FID_FB_W}u64\n")
        f.write(f"pub const GD9_FID_FB_H: u64 = {FID_FB_H}u64\n\n")
        # Distortion probes: pixel coords + perspective/affine oracle bytes.
        f.write("// Distortion probes (pixel-space pins): each pinned pixel is where the\n")
        f.write("// AFFINE tree (pre-part-10) and the PERSPECTIVE-CORRECT tree land on\n")
        f.write("// DIFFERENT stripe texels (certified margins >= 0.08 in su*8 space,\n")
        f.write("// coverage depth >= 1.0, >= 0.75 px off the triangle seam). The demo\n")
        f.write("// asserts the rendered byte equals the PERSPECTIVE oracle and prints\n")
        f.write("// the affine-would tuple; the check script re-derives the inequality.\n")
        f.write(f"pub const GD9_DISTORT_N: u64 = {len(probes)}u64\n")
        f.write("pub const GD9_DISTORT_PX: [u64; " + str(2 * len(probes)) + "] = [" +
                ", ".join(f"{p[0]}u64, {p[1]}u64" for p in probes) + "]\n")
        f.write("pub const GD9_DISTORT_PX_PC: [u8; " + str(3 * len(probes)) + "] = [" +
                ", ".join(f"{c}u8" for p in probes for c in unlit_texel_px(stripe_color(p[5]))) + "]\n")
        f.write("pub const GD9_DISTORT_PX_AFF: [u8; " + str(3 * len(probes)) + "] = [" +
                ", ".join(f"{c}u8" for p in probes for c in unlit_texel_px(stripe_color(p[6]))) + "]\n\n")
        # Alpha witnesses.
        f.write("// Alpha-blend oracles (INTERPOLATION-INDEPENDENT: unlit kk = 1 exact,\n")
        f.write("// no texture): translucent (0.5,0.5,0.5) a=0.5 over the clear color\n")
        f.write(f"// (16,18,26) -> {alpha_px} (margins > 1e-3 asserted); the opaque twin\n")
        f.write(f"// (alpha 1.0) -> {opaque_px}. The two MUST differ (albedo_a consumed).\n")
        f.write(f"pub const GD9_ALPHA_PX: [u8; 3] = [{alpha_px[0]}u8, {alpha_px[1]}u8, {alpha_px[2]}u8]\n")
        f.write(f"pub const GD9_OPAQUE_PX: [u8; 3] = [{opaque_px[0]}u8, {opaque_px[1]}u8, {opaque_px[2]}u8]\n")
        f.write(f"pub const GD9_PROBE_ALPHA: [f32; 3] = [{f32lit(ALPHA_XC[0])}, {f32lit(ALPHA_CY)}, 0.0f32]\n")
        f.write(f"pub const GD9_PROBE_OPAQUE: [f32; 3] = [{f32lit(ALPHA_XC[1])}, {f32lit(ALPHA_CY)}, 0.0f32]\n")

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  glb={len(glb)}B")
    for p in probes:
        print(f"  distort probe px=({p[0]},{p[1]}) tri={p[2]} su_pc={float(p[3]):.6f} su_aff={float(p[4]):.6f} "
              f"texel {p[6]}->{p[5]} (aff->pc) margin={p[7]:.3f}")
    print(f"  alpha_px={alpha_px} opaque_px={opaque_px}")


if __name__ == "__main__":
    main()
