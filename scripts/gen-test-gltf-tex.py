#!/usr/bin/env python3
"""Oracle generator for the glTF texture-pipeline tests (Arc A deepening).

Emits runtime/gltf_tex_test_data.blood: textured-quad GLB scenes (Pillow-
encoded PNG payloads, analytically-known quadrant ground truth), their
data-URI / shared-texture / default-sampler / source-less variants, an
undecodable-payload fallback case, and a fail-closed rejection battery for
malformed texture references (GLTF_E_TEXTURE class + the buffer-mirrored URI
codes).

KHR extension assets (Arc A deepening part 4 - curated KHR extensions):
KHR_texture_transform UV-bake oracles (offset/scale dyadic combos hand-
computable; rotation cases come from bake_uv - an INDEPENDENT reference
derived from the spec text + official test assets + tool exports, R131 part
7), KHR_materials_emissive_strength arithmetic oracles, KHR_materials_unlit
flag assets, and the KHR rejection battery (GLTF_E_EXTENSION for uncurated
names, GLTF_E_EXT_PAYLOAD for malformed curated payloads, GLTF_E_FIELD for
container-type errors).

Regenerate (repo root):  python3 scripts/gen-test-gltf-tex.py
"""
import io
import json
import math
import os
import struct
import zlib

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "runtime", "gltf_tex_test_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

# Error codes mirror runtime/gltf_import.blood's GLTF_E_* constants.
E_FIELD = 6
E_EXTENSION = 17
E_EXT_URI = 19
E_DATA_URI = 20
E_TEXTURE = 28
E_EXT_PAYLOAD = 31


# --------------------------------------------------------------------------
# KHR arc oracle helpers.
# --------------------------------------------------------------------------

def f32(x):
    """The exact f32 value of x, as a Python float (f64 holding an f32)."""
    return struct.unpack("<f", struct.pack("<f", x))[0]


def lit_f32(x):
    """Blood f32 literal string that round-trips to the exact f32 bits."""
    return repr(f32(x)) + "f32"


def bake_uv(u, v, ox, oy, rot, sx, sy):
    """Independent reference for the importer's KHR_texture_transform bake.

    PROVENANCE (Arc A deepening part 7 / R131): this is NOT a mirror of the
    Blood tree - it was derived from the published spec text and tool exports
    BEFORE the sign flip landed, per the R130 independent-reference method:
      * spec README example ("lower left quadrant ... rotated clockwise
        90deg" for offset [0,1], rotation pi/2, scale [0.5,0.5]) + the
        top-left UV-origin implementation note;
      * KhronosGroup/glTF-Sample-Assets TextureTransformMultiTest self-
        consistency (the extension transform must map raw UVs onto the same
        chart region as the asset's baked Sample control column);
      * three.js GLTFLoader PR #34033 matrix rows (rx*c, ry*s / -rx*s, ry*c)
        under flipY=false; Babylon.js wAng = -rotation with center 0.
    The importer converts every parameter JSON-f64 -> f32 at parse time, then
    bakes per vertex ENTIRELY in f32 with the pinned tree:
        c = cos(rot); s = sin(rot)          (std.f32, f32 input)
        a = c*sx; b = s*sy; d = s*sx; e = c*sy
        u' = ((a*u) + (b*v)) + ox
        v' = ((e*v) - (d*u)) + oy
    Each f32() below rounds one operation, mirroring IEEE f32 arithmetic
    exactly (f32xf32 products/sums/differences are exact in f64, so rounding
    the f64 result once == the correctly-rounded f32 operation). std.f32.cos/
    sin agreement with math.cos/sin (f32 input, f64 result, packed) was
    VERIFIED BIT-EXACT across native arm64 + wasm32-wasip1 legs and against
    this oracle on the angles used here (and 12 probe angles); the emitted
    literals pin those exact bits, so any future libm drift fires loudly.
    (The pre-R131 tree carried the transposed rotation - u' had -(b*v), v'
    had +(d*u); see runtime/gltf_import.blood CONVENTION RECORD.)
    """
    ox, oy, rot, sx, sy = f32(ox), f32(oy), f32(rot), f32(sx), f32(sy)
    c = f32(math.cos(rot))
    s = f32(math.sin(rot))
    a = f32(c * sx)
    b = f32(s * sy)
    d = f32(s * sx)
    e = f32(c * sy)
    up = f32(f32(f32(a * f32(u)) + f32(b * f32(v))) + ox)
    vp = f32(f32(f32(e * f32(v)) - f32(d * f32(u))) + oy)
    return up, vp


def bake_quad(transform):
    """Bake the quad's four corner UVs (TL,TR,BR,BL order) through a transform
    dict {ox, oy, rot, sx, sy} (missing keys take spec defaults)."""
    ox = transform.get("ox", 0.0)
    oy = transform.get("oy", 0.0)
    rot = transform.get("rot", 0.0)
    sx = transform.get("sx", 1.0)
    sy = transform.get("sy", 1.0)
    corners = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]
    out = []
    for u, v in corners:
        up, vp = bake_uv(u, v, ox, oy, rot, sx, sy)
        out += [up, vp]
    return out


def to_output_order(src_uv):
    """Permute a SOURCE-order (TL,TR,BR,BL) UV stream into the IMPORTER's
    OUTPUT vertex order. The chunker accumulates triangles greedily: idx
    [0,3,2, 0,2,1] yields output vertices [src0, src3, src2, src1] =
    (TL,BL,BR,TR). The cube oracle in gen-test-glb.py emits its expected
    streams in this same output order; these constants must match it or the
    element-wise comparison reads the wrong slots."""
    order = [0, 3, 2, 1]
    out = []
    for s in order:
        out += [src_uv[s * 2], src_uv[s * 2 + 1]]
    return out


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


def quadrant_png():
    """4x4 RGBA quadrant pattern: TL red, TR green, BL blue, BR yellow."""
    im = Image.new("RGBA", (4, 4))
    px = im.load()
    for y in range(4):
        for x in range(4):
            if y < 2 and x < 2:
                px[x, y] = (255, 0, 0, 255)
            elif y < 2:
                px[x, y] = (0, 255, 0, 255)
            elif x < 2:
                px[x, y] = (0, 0, 255, 255)
            else:
                px[x, y] = (255, 255, 0, 255)
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


def quad_ground_truth():
    """Analytic RGBA8 ground truth for quadrant_png (independent of decoder)."""
    out = bytearray()
    for y in range(4):
        for x in range(4):
            if y < 2 and x < 2:
                out += bytes([255, 0, 0, 255])
            elif y < 2:
                out += bytes([0, 255, 0, 255])
            elif x < 2:
                out += bytes([0, 0, 255, 255])
            else:
                out += bytes([255, 255, 0, 255])
    return bytes(out)


def solid_png(rgb):
    """4x4 RGBA solid-color PNG (part 8 slot assets: distinct, decodable
    payloads for the non-baseColor slot textures - import-level witnesses do
    not probe their texels, but distinct colors keep records distinguishable)."""
    im = Image.new("RGBA", (4, 4), (rgb[0], rgb[1], rgb[2], 255))
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


def slot_scene(png_a, png_b, png_c, png_d):
    """Part 8 slot scene: the fixed quad geometry + FOUR images (A quadrant,
    B/C/D solids) and ONE material exercising every slot:
      baseColorTexture        -> texture 0 (image A)   [the witnessed lane]
      metallicRoughnessTexture-> texture 1 (image B)   [inside pbr, per spec]
      normalTexture           -> texture 2 (image C), scale 0.75
      occlusionTexture        -> texture 3 (image D), strength 0.5, texCoord 1
      emissiveTexture         -> texture 1 (image B AGAIN - the cross-slot
                                 dedup witness: B decodes ONCE, texs==4 not 5)
    Expected resolution (material 0): base_tex=0; slots MR tex=1 tc=0,
    NRM tex=2 tc=0 scale=0.75, OCC tex=3 tc=1 strength=0.5, EMI tex=1 tc=0
    (dedup hit on B). Reports: aggregate TEXTURE_SKIPPED(0) at parse + four
    GLTF_R_SLOT_*_STORED(0) at resolve (MR, NRM, OCC, EMI order)."""
    pos = [-1, 1, 0, 1, 1, 0, 1, -1, 0, -1, -1, 0]
    nrm = [0, 0, 1] * 4
    uv = [0, 0, 1, 0, 1, 1, 0, 1]
    idx = [0, 3, 2, 0, 2, 1]
    bin_data = b""
    def align4():
        nonlocal bin_data
        pad = (-len(bin_data)) % 4
        bin_data += b"\x00" * pad
    align4()
    bv_pos = len(bin_data); bin_data += struct.pack("<%df" % len(pos), *pos)
    align4()
    bv_nrm = len(bin_data); bin_data += struct.pack("<%df" % len(nrm), *nrm)
    align4()
    bv_uv = len(bin_data); bin_data += struct.pack("<%df" % len(uv), *uv)
    align4()
    bv_idx = len(bin_data); bin_data += struct.pack("<%dH" % len(idx), *idx)
    align4()
    bv_a = len(bin_data); bin_data += png_a
    align4()
    bv_b = len(bin_data); bin_data += png_b
    align4()
    bv_c = len(bin_data); bin_data += png_c
    align4()
    bv_d = len(bin_data); bin_data += png_d
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-gltf-tex"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "SlotNode", "mesh": 0}],
        "meshes": [{"primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3, "material": 0}]}],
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
            {"buffer": 0, "byteOffset": bv_a, "byteLength": len(png_a)},
            {"buffer": 0, "byteOffset": bv_b, "byteLength": len(png_b)},
            {"buffer": 0, "byteOffset": bv_c, "byteLength": len(png_c)},
            {"buffer": 0, "byteOffset": bv_d, "byteLength": len(png_d)},
        ],
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": [{
            "name": "SlotMat",
            "pbrMetallicRoughness": {
                "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                "metallicFactor": 0.0,
                "roughnessFactor": 0.9,
                "baseColorTexture": {"index": 0},
                "metallicRoughnessTexture": {"index": 1},
            },
            "normalTexture": {"index": 2, "scale": 0.75},
            "occlusionTexture": {"index": 3, "strength": 0.5, "texCoord": 1},
            "emissiveTexture": {"index": 1},
        }],
        "samplers": [{"wrapS": 33071, "wrapT": 10497, "minFilter": 9728, "magFilter": 9985}],
        "textures": [{"source": 0, "sampler": 0}, {"source": 1, "sampler": 0},
                     {"source": 2, "sampler": 0}, {"source": 3, "sampler": 0}],
        "images": [{"bufferView": 4, "mimeType": "image/png"},
                   {"bufferView": 5, "mimeType": "image/png"},
                   {"bufferView": 6, "mimeType": "image/png"},
                   {"bufferView": 7, "mimeType": "image/png"}],
    }
    return jobj, bin_data


def base_scene(png_bytes, two_prims=False, sampler=None, texture=None, image=None):
    """The textured-quad scene; geometry fixed, texture slots parameterized."""
    # Geometry: quad in XY plane facing +Z, CCW from outside (the engine's
    # winding convention - GPU lanes cull back faces with FrontFace_CCW);
    #   v0 TL (-1, 1, 0) uv (0,0); v1 TR (1,1,0) uv (1,0)
    #   v2 BR (1,-1,0) uv (1,1);  v3 BL (-1,-1,0) uv (0,1)
    pos = [-1, 1, 0, 1, 1, 0, 1, -1, 0, -1, -1, 0]
    nrm = [0, 0, 1] * 4
    uv = [0, 0, 1, 0, 1, 1, 0, 1]
    idx = [0, 3, 2, 0, 2, 1]  # (TL,BL,BR) + (TL,BR,TR): CCW seen from +Z
    bin_data = b""
    def align4():
        nonlocal bin_data
        pad = (-len(bin_data)) % 4
        bin_data += b"\x00" * pad
    align4()
    bv_pos = len(bin_data); bin_data += struct.pack("<%df" % len(pos), *pos)
    align4()
    bv_nrm = len(bin_data); bin_data += struct.pack("<%df" % len(nrm), *nrm)
    align4()
    bv_uv = len(bin_data); bin_data += struct.pack("<%df" % len(uv), *uv)
    align4()
    bv_idx = len(bin_data); bin_data += struct.pack("<%dH" % len(idx), *idx)
    align4()
    bv_png = len(bin_data); bin_data += png_bytes

    accessors = [
        {"bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"},
        {"bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC3"},
        {"bufferView": 2, "componentType": 5126, "count": 4, "type": "VEC2"},
        {"bufferView": 3, "componentType": 5123, "count": 6, "type": "SCALAR"},
    ]
    buffer_views = [
        {"buffer": 0, "byteOffset": bv_pos, "byteLength": len(pos) * 4},
        {"buffer": 0, "byteOffset": bv_nrm, "byteLength": len(nrm) * 4},
        {"buffer": 0, "byteOffset": bv_uv, "byteLength": len(uv) * 4},
        {"buffer": 0, "byteOffset": bv_idx, "byteLength": len(idx) * 2},
        {"buffer": 0, "byteOffset": bv_png, "byteLength": len(png_bytes)},
    ]
    prim = {"mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3, "material": 0}
    prims = [prim]
    materials = [{"name": "QuadMat",
                  "pbrMetallicRoughness": {
                      "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                      "metallicFactor": 0.0,
                      "roughnessFactor": 0.9,
                      "baseColorTexture": {"index": 0}}}]
    if two_prims:
        prim2 = dict(prim)
        prim2["material"] = 1
        prims.append(prim2)
        mat2 = json.loads(json.dumps(materials[0]))
        mat2["name"] = "QuadMat2"
        materials.append(mat2)
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-gltf-tex"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "QuadNode", "mesh": 0}],
        "meshes": [{"primitives": prims}],
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": materials,
        "samplers": sampler if sampler is not None else [{"wrapS": 33071, "wrapT": 10497, "minFilter": 9728, "magFilter": 9985}],
        "textures": texture if texture is not None else [{"source": 0, "sampler": 0}],
        "images": image if image is not None else [{"bufferView": 4, "mimeType": "image/png"}],
    }
    return jobj, bin_data


def khr_texinfo(transform):
    """A baseColorTexture object carrying a KHR_texture_transform extension
    (the spec's attachment point: the textureInfo object, NOT textures[])."""
    ext = {"KHR_texture_transform": transform}
    return {"index": 0, "extensions": ext}


def mat_only_scene(materials):
    """Quad geometry with the given materials and NO texture tables (pure
    material-extension witnesses: no PNG bv, no samplers/textures/images)."""
    pos = [-1, 1, 0, 1, 1, 0, 1, -1, 0, -1, -1, 0]
    nrm = [0, 0, 1] * 4
    uv = [0, 0, 1, 0, 1, 1, 0, 1]
    idx = [0, 3, 2, 0, 2, 1]
    bin_data = b""
    def align4():
        nonlocal bin_data
        pad = (-len(bin_data)) % 4
        bin_data += b"\x00" * pad
    align4()
    bv_pos = len(bin_data); bin_data += struct.pack("<%df" % len(pos), *pos)
    align4()
    bv_nrm = len(bin_data); bin_data += struct.pack("<%df" % len(nrm), *nrm)
    align4()
    bv_uv = len(bin_data); bin_data += struct.pack("<%df" % len(uv), *uv)
    align4()
    bv_idx = len(bin_data); bin_data += struct.pack("<%dH" % len(idx), *idx)
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-test-gltf-tex"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "QuadNode", "mesh": 0}],
        "meshes": [{"primitives": [{
            "mode": 4,
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3, "material": 0}]}],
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
        ],
        "buffers": [{"byteLength": len(bin_data)}],
        "materials": materials,
    }
    return jobj, bin_data


def emit_bytes(f, name, data, per_line=20):
    f.write(f"pub const {name}: [u8; {len(data)}] = [\n")
    line = []
    for b in data:
        line.append(f"0x{b:02X}")
        if len(line) == per_line:
            f.write("    " + ", ".join(line) + ",\n")
            line = []
    if line:
        f.write("    " + ", ".join(line) + ",\n")
    f.write("]\n\n")


def main():
    png = quadrant_png()
    gt = quad_ground_truth()
    assert len(gt) == 4 * 4 * 4

    jobj, bin_data = base_scene(png)
    quad_glb = glb_pack(jobj, bin_data)

    # data-URI image variant: GLB container (geometry stays in the BIN chunk -
    # accessors reference bufferViews), image embedded as a base64 data URI.
    # Data-URI images are legal in any container; the resolver takes the uri
    # path regardless.
    import base64
    b64 = base64.b64encode(png).decode("ascii")
    jobj_uri, bin_uri = base_scene(png)
    jobj_uri["images"] = [{"uri": "data:image/png;base64," + b64, "mimeType": "image/png"}]
    uri_glb = glb_pack(jobj_uri, bin_uri)

    # undecodable-payload variant: bufferView holds signature-only junk.
    jobj_bad, bin_bad = base_scene(b"\x89PNG\r\n\x1a\n")
    badpng_glb = glb_pack(jobj_bad, bin_bad)

    # shared-texture variant: two primitives/materials -> ONE decoded record.
    jobj_shared, bin_shared = base_scene(png, two_prims=True)
    shared_glb = glb_pack(jobj_shared, bin_shared)

    # default-sampler variant: texture references NO sampler (spec defaults).
    jobj_ns, bin_ns = base_scene(png, sampler=[{"wrapS": 33071, "wrapT": 10497, "minFilter": 9728, "magFilter": 9985}],
                                 texture=[{"source": 0}])
    nosamp_glb = glb_pack(jobj_ns, bin_ns)

    # source-less texture variant: legal-but-empty texture -> skip report.
    jobj_nosrc, bin_nosrc = base_scene(png, texture=[{"sampler": 0}])
    nosrc_glb = glb_pack(jobj_nosrc, bin_nosrc)

    # ---- rejection battery ----
    def mutate(fn):
        j, b = base_scene(png)
        fn(j)
        return glb_pack(j, b)

    def m_tex_oor(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"]["index"] = 5
    def m_src_oor(j):
        j["textures"][0]["source"] = 3
    def m_sampler_oor(j):
        j["textures"][0]["sampler"] = 2
    def m_img_no_bv(j):
        del j["images"][0]["bufferView"]
    def m_mime_jpeg(j):
        j["images"][0]["mimeType"] = "image/jpeg"
    def m_mime_missing(j):
        del j["images"][0]["mimeType"]
    def m_bv_oor(j):
        j["images"][0]["bufferView"] = 9
    def m_wrap_invalid(j):
        j["samplers"][0]["wrapS"] = 7
    def m_filter_invalid(j):
        j["samplers"][0]["magFilter"] = 9986  # mipmap filter illegal for mag
    def m_bct_no_index(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = {}
    def m_ext_uri_img(j):
        j["images"][0] = {"uri": "texture.png", "mimeType": "image/png"}
    def m_bad_data_uri(j):
        j["images"][0] = {"uri": "data:image/png,notbase64", "mimeType": "image/png"}
    def m_datauri_jpeg(j):
        import base64 as b64mod
        j["images"][0] = {"uri": "data:image/jpeg;base64," + b64mod.b64encode(png).decode("ascii")}

    rejects = [
        ("TEX_OOR", mutate(m_tex_oor), E_TEXTURE),
        ("SRC_OOR", mutate(m_src_oor), E_TEXTURE),
        ("SAMPLER_OOR", mutate(m_sampler_oor), E_TEXTURE),
        ("IMG_NO_BV", mutate(m_img_no_bv), E_TEXTURE),
        ("MIME_JPEG", mutate(m_mime_jpeg), E_TEXTURE),
        ("MIME_MISSING", mutate(m_mime_missing), E_TEXTURE),
        ("BV_OOR", mutate(m_bv_oor), E_TEXTURE),
        ("WRAP_INVALID", mutate(m_wrap_invalid), E_TEXTURE),
        ("FILTER_INVALID", mutate(m_filter_invalid), E_TEXTURE),
        ("BCT_NO_INDEX", mutate(m_bct_no_index), E_TEXTURE),
        ("EXT_URI_IMG", mutate(m_ext_uri_img), E_EXT_URI),
        ("BAD_DATA_URI", mutate(m_bad_data_uri), E_DATA_URI),
        ("DATAURI_JPEG", mutate(m_datauri_jpeg), E_TEXTURE),
    ]

    # ---- KHR extension assets (curated KHR arc) ----
    PI_2 = 1.5707963267948966  # pi/2 as an f64 literal (f32-packs to f32(pi/2))

    # KHR_texture_transform positives (textureInfo attachment point).
    # offset-only: dyadic hand-computable corners (cross-checked vs bake_uv).
    off_t = {"offset": [0.5, 0.0]}
    j, b = base_scene(png)
    j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = khr_texinfo(off_t)
    khroff_glb = glb_pack(j, b)
    khroff_uv = bake_quad({"ox": 0.5, "oy": 0.0})
    assert khroff_uv == [0.5, 0.0, 1.5, 0.0, 1.5, 1.0, 0.5, 1.0], khroff_uv

    # offset + non-uniform scale (rotation 0): dyadic corners.
    ofs_t = {"offset": [0.25, 0.5], "scale": [0.5, 2.0]}
    j, b = base_scene(png)
    j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = khr_texinfo(ofs_t)
    khrofs_glb = glb_pack(j, b)
    khrofs_uv = bake_quad({"ox": 0.25, "oy": 0.5, "sx": 0.5, "sy": 2.0})
    assert khrofs_uv == [0.25, 0.5, 0.75, 0.5, 0.75, 2.5, 0.25, 2.5], khrofs_uv

    # rotation pi/2 (cos != 0 exactly in f32: -4.371139e-8; sin == 1.0 exact):
    # oracle-mirrored literals (NOT dyadic - the generator packs exact bits).
    rot_t = {"rotation": PI_2}
    j, b = base_scene(png)
    j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = khr_texinfo(rot_t)
    khrrot_glb = glb_pack(j, b)
    khrrot_uv = bake_quad({"rot": PI_2})

    # rotation 0.5 rad + non-uniform scale + offset (full mixed combo).
    rsc_t = {"rotation": 0.5, "scale": [2.0, 0.5], "offset": [0.125, -0.25]}
    j, b = base_scene(png)
    j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = khr_texinfo(rsc_t)
    khrrsc_glb = glb_pack(j, b)
    khrrsc_uv = bake_quad({"rot": 0.5, "sx": 2.0, "sy": 0.5, "ox": 0.125, "oy": -0.25})

    # rotation -pi/2 (R131 part 7): negative-angle DIRECTION witness. The
    # verification flipped the sign of the s terms, so a negative angle pins
    # the rotation direction end-to-end (magnitude alone cannot: +theta and
    # -theta agree under the transposed tree too). cos is even / sin odd at
    # this angle on every leg (asserted by the trig-precondition test).
    rotneg_t = {"rotation": -PI_2}
    j, b = base_scene(png)
    j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = khr_texinfo(rotneg_t)
    khrrotneg_glb = glb_pack(j, b)
    khrrotneg_uv = bake_quad({"rot": -PI_2})

    # empty transform object: spec defaults everywhere -> identity bake (the
    # baked UVs must equal the authored stream BIT-EXACTLY).
    j, b = base_scene(png)
    j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = khr_texinfo({})
    khrdef_glb = glb_pack(j, b)

    # KHR_materials_emissive_strength positives (three materials, no textures):
    #   mat0: factor [0.2,0.4,0.6] x strength 2.5 -> (0.5,1.0,1.5) dyadic-exact
    #   mat1: factor [0.1,0.2,0.3] x strength 0.0 -> zeros
    #   mat2: extensions {} (empty) -> default strength 1.0 -> factor verbatim
    es_mats = [
        {"name": "ESMat0", "emissiveFactor": [0.2, 0.4, 0.6],
         "extensions": {"KHR_materials_emissive_strength": {"emissiveStrength": 2.5}}},
        {"name": "ESMat1", "emissiveFactor": [0.1, 0.2, 0.3],
         "extensions": {"KHR_materials_emissive_strength": {"emissiveStrength": 0.0}}},
        {"name": "ESMat2", "emissiveFactor": [0.2, 0.4, 0.6], "extensions": {}},
    ]
    j, b = mat_only_scene(es_mats)
    khr_es_glb = glb_pack(j, b)
    es0_em = [f32(0.2 * 2.5), f32(0.4 * 2.5), f32(0.6 * 2.5)]
    es1_em = [f32(0.1 * 0.0), f32(0.2 * 0.0), f32(0.3 * 0.0)]
    es2_em = [f32(0.2), f32(0.4), f32(0.6)]

    # KHR_materials_unlit positive (texture kept for realism): flag stored +
    # report; factors untouched.
    j, b = base_scene(png)
    j["materials"][0]["extensions"] = {"KHR_materials_unlit": {}}
    khr_unlit_glb = glb_pack(j, b)

    # Combined witness: texture_transform + emissive_strength + unlit on one
    # material (composition + the determinism double-import asset).
    j, b = base_scene(png)
    j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = khr_texinfo(off_t)
    j["materials"][0]["emissiveFactor"] = [0.2, 0.4, 0.6]
    j["materials"][0]["extensions"] = {
        "KHR_materials_emissive_strength": {"emissiveStrength": 2.5},
        "KHR_materials_unlit": {},
    }
    khr_all_glb = glb_pack(j, b)
    khr_all_uv = khroff_uv
    khr_all_em = es0_em

    # ---- KHR rejection battery ----
    def kmTexinfoUnknown(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = \
            {"index": 0, "extensions": {"KHR_something": {}}}
    def kmMatUnknown(j):
        # UNCURATION regression pin: a material-level extension outside the
        # curated set STILL refuses (GLTF_E_EXTENSION, code 17).
        j["materials"][0]["extensions"] = {"KHR_materials_ior": {"ior": 1.5}}
    def kmEsNeg(j):
        j["materials"][0]["extensions"] = {"KHR_materials_emissive_strength": {"emissiveStrength": -1.0}}
    def kmEsType(j):
        j["materials"][0]["extensions"] = {"KHR_materials_emissive_strength": {"emissiveStrength": "2.5"}}
    def kmEsKey(j):
        j["materials"][0]["extensions"] = {"KHR_materials_emissive_strength": {"emissiveStrength": 2.5, "foo": 1}}
    def kmEsNotObj(j):
        j["materials"][0]["extensions"] = {"KHR_materials_emissive_strength": [2.5]}
    def kmUnlitKey(j):
        j["materials"][0]["extensions"] = {"KHR_materials_unlit": {"foo": 1}}
    def kmUnlitNotObj(j):
        j["materials"][0]["extensions"] = {"KHR_materials_unlit": True}
    def kmTtTexCoord(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = \
            {"index": 0, "extensions": {"KHR_texture_transform": {"texCoord": 1}}}
    def kmTtOffsetLen(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = \
            {"index": 0, "extensions": {"KHR_texture_transform": {"offset": [1.0]}}}
    def kmTtKey(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = \
            {"index": 0, "extensions": {"KHR_texture_transform": {"offset": [0.0, 0.0], "foo": 1}}}
    def kmTtNotObj(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = \
            {"index": 0, "extensions": {"KHR_texture_transform": "transform"}}
    def kmMatExtReq(j):
        j["materials"][0]["extensions"] = {"KHR_materials_unlit": {}}
        j["materials"][0]["extensionsRequired"] = ["KHR_materials_unlit"]
    def kmTtExtReq(j):
        j["materials"][0]["pbrMetallicRoughness"]["baseColorTexture"] = \
            {"index": 0, "extensions": {"KHR_texture_transform": {}},
             "extensionsRequired": ["KHR_texture_transform"]}

    khr_rejects = [
        ("KHR_TEXINFO_UNKNOWN", mutate(kmTexinfoUnknown), E_EXTENSION),
        ("KHR_MAT_UNKNOWN", mutate(kmMatUnknown), E_EXTENSION),
        ("KHR_ES_NEG", mutate(kmEsNeg), E_EXT_PAYLOAD),
        ("KHR_ES_TYPE", mutate(kmEsType), E_FIELD),
        ("KHR_ES_KEY", mutate(kmEsKey), E_EXT_PAYLOAD),
        ("KHR_ES_NOTOBJ", mutate(kmEsNotObj), E_FIELD),
        ("KHR_UNLIT_KEY", mutate(kmUnlitKey), E_EXT_PAYLOAD),
        ("KHR_UNLIT_NOTOBJ", mutate(kmUnlitNotObj), E_FIELD),
        ("KHR_TT_TEXCOORD", mutate(kmTtTexCoord), E_EXT_PAYLOAD),
        ("KHR_TT_OFFSET_LEN", mutate(kmTtOffsetLen), E_FIELD),
        ("KHR_TT_KEY", mutate(kmTtKey), E_EXT_PAYLOAD),
        ("KHR_TT_NOTOBJ", mutate(kmTtNotObj), E_FIELD),
        ("KHR_MAT_EXTREQ", mutate(kmMatExtReq), E_EXTENSION),
        ("KHR_TT_EXTREQ", mutate(kmTtExtReq), E_EXTENSION),
    ]

    # ---- part 8: non-baseColor texture slots (stored + reported) ----
    # Four images: A quadrant (baseColor), B/C/D solids. B is referenced TWICE
    # (metallicRoughness + emissive) - the cross-slot dedup witness: B decodes
    # ONCE, so texs == 4 (not 5). Expected resolution (material 0):
    #   base_tex=0; MR tex=1 tc=0 scale=1 strength=1;
    #   NRM tex=2 tc=0 scale=0.75 strength=1; OCC tex=3 tc=1 scale=1
    #   strength=0.5; EMI tex=1 (dedup hit) tc=0 scale=1 strength=1.
    # Reports: aggregate TEXTURE_SKIPPED(0) at parse + four
    # GLTF_R_SLOT_*_STORED(0) at resolve (MR, NRM, OCC, EMI order) = 5 total.
    png_b = solid_png((200, 40, 200))   # magenta - MR + EMI (shared)
    png_c = solid_png((40, 200, 200))   # cyan    - NRM
    png_d = solid_png((200, 120, 40))   # orange  - OCC
    j, b = slot_scene(png, png_b, png_c, png_d)
    slot_glb = glb_pack(j, b)

    def smut(fn):
        jj, bb = slot_scene(png, png_b, png_c, png_d)
        fn(jj)
        return glb_pack(jj, bb)

    def ms_mr_notobj(j):
        j["materials"][0]["pbrMetallicRoughness"]["metallicRoughnessTexture"] = 5
    def ms_nrm_no_index(j):
        j["materials"][0]["normalTexture"] = {}
    def ms_occ_index_neg(j):
        j["materials"][0]["occlusionTexture"] = {"index": -1}
    def ms_emi_index_str(j):
        j["materials"][0]["emissiveTexture"] = {"index": "0"}
    def ms_nrm_texcoord_str(j):
        j["materials"][0]["normalTexture"] = {"index": 2, "texCoord": "x"}
    def ms_nrm_scale_str(j):
        j["materials"][0]["normalTexture"] = {"index": 2, "scale": "x"}
    def ms_mr_tex_oor(j):
        j["materials"][0]["pbrMetallicRoughness"]["metallicRoughnessTexture"] = {"index": 9}
    def ms_occ_img_no_bv(j):
        del j["images"][3]["bufferView"]
    def ms_mr_khr_uncurated(j):
        j["materials"][0]["pbrMetallicRoughness"]["metallicRoughnessTexture"] = \
            {"index": 1, "extensions": {"KHR_something": {}}}
    def ms_mr_tt_texcoord(j):
        j["materials"][0]["pbrMetallicRoughness"]["metallicRoughnessTexture"] = \
            {"index": 1, "extensions": {"KHR_texture_transform": {"texCoord": 1}}}

    slot_rejects = [
        ("SLOT_MR_NOTOBJ", smut(ms_mr_notobj), E_TEXTURE),
        ("SLOT_NRM_NO_INDEX", smut(ms_nrm_no_index), E_TEXTURE),
        ("SLOT_OCC_INDEX_NEG", smut(ms_occ_index_neg), E_TEXTURE),
        ("SLOT_EMI_INDEX_STR", smut(ms_emi_index_str), E_TEXTURE),
        ("SLOT_NRM_TC_STR", smut(ms_nrm_texcoord_str), E_FIELD),
        ("SLOT_NRM_SCALE_STR", smut(ms_nrm_scale_str), E_FIELD),
        ("SLOT_MR_TEX_OOR", smut(ms_mr_tex_oor), E_TEXTURE),
        ("SLOT_OCC_IMG_NO_BV", smut(ms_occ_img_no_bv), E_TEXTURE),
        ("SLOT_MR_KHR_UNCURATED", smut(ms_mr_khr_uncurated), E_EXTENSION),
        ("SLOT_MR_TT_TEXCOORD", smut(ms_mr_tt_texcoord), E_EXT_PAYLOAD),
    ]

    # ---- part 8: graceful-skip slot scene (the baseColor lane's degradation
    # mirrors, pinned for the slot lanes too). SAME document shape as the slot
    # oracle scene except: image C (the NRM payload) is signature-only junk
    # (undecodable -> GLTF_R_TEXTURE_SKIPPED, NRM tex stays -1) and texture 3
    # (the OCC ref) carries NO source (source-less -> GLTF_R_TEXTURE_SKIPPED,
    # OCC tex stays -1). Expected: base A -> tex 0; MR B -> tex 1 (stored);
    # NRM skip; OCC skip; EMI dedup-hits B -> tex 1 (stored). texs == 2 (A+B;
    # C never decodes, D stays unreferenced). Reports (deterministic order):
    # aggregate TEXTURE_SKIPPED(0), MR_STORED(0), TEXTURE_SKIPPED(0) [NRM],
    # TEXTURE_SKIPPED(0) [OCC], EMI_STORED(0) = 5 total; ZERO NRM/OCC
    # SLOT_STORED reports (nothing was stored for those slots). The skipped
    # slots KEEP their parse-level params (NRM scale 0.75, OCC strength 0.5 +
    # texCoord 1) - reference data survives a payload failure.
    junk_png = b"\x89PNG\r\n\x1a\n"
    j, b = slot_scene(png, png_b, junk_png, png_d)
    j["textures"][3] = {"sampler": 0}
    slotb_glb = glb_pack(j, b)

    with open(OUT, "w") as f:
        f.write("// --------------------------------------------------------------------\n")
        f.write("// GENERATED FILE - DO NOT EDIT BY HAND.\n")
        f.write("// Regenerate (repo root):  python3 scripts/gen-test-gltf-tex.py\n")
        f.write("//\n")
        f.write("// Oracle constants for the glTF texture-pipeline tests in\n")
        f.write("// runtime/gltf_import_tests.blood (Arc A deepening). Textured-quad\n")
        f.write("// scenes carry Pillow-encoded PNG payloads; the RGBA ground truth is\n")
        f.write("// ANALYTIC (quadrant constants, independent of any decoder).\n")
        f.write("// --------------------------------------------------------------------\n")
        f.write("\nnamespace niubee.runtime\n\n")
        emit_bytes(f, "GTT_QUAD_GLB", quad_glb)
        emit_bytes(f, "GTT_QUAD_TEX_RGBA", gt)
        f.write("pub const GTT_QUAD_W: u64 = 4u64\n")
        f.write("pub const GTT_QUAD_H: u64 = 4u64\n\n")
        emit_bytes(f, "GTT_URI_GLB", uri_glb)
        emit_bytes(f, "GTT_BADPNG_GLB", badpng_glb)
        emit_bytes(f, "GTT_SHARED_GLB", shared_glb)
        emit_bytes(f, "GTT_NOSAMP_GLB", nosamp_glb)
        emit_bytes(f, "GTT_NOSRC_GLB", nosrc_glb)
        f.write("// ---- texture rejection battery ----\n")
        f.write(f"pub const GTT_RJ_N: u64 = {len(rejects)}u64\n\n")
        for i, (name, data, code) in enumerate(rejects):
            f.write(f"// case {i}: {name} -> code {code}\n")
            f.write(f'pub const GTT_RJ{i}_NAME: str = "{name}"\n')
            f.write(f"pub const GTT_RJ{i}_CODE: u64 = {code}u64\n")
            emit_bytes(f, f"GTT_RJ{i}_BYTES", data)
        # ---- KHR extension assets (curated KHR arc) ----
        f.write("// ---- KHR extension assets (Arc A deepening part 4) ----\n")
        f.write("// Curated set: KHR_texture_transform (UV bake at import),\n")
        f.write("// KHR_materials_emissive_strength (factor scaling),\n")
        f.write("// KHR_materials_unlit (stored flag + report). Rotation oracles\n")
        f.write("// come from bake_uv - an INDEPENDENT reference derived from the\n")
        f.write("// spec text + official test assets + tool exports (R131 part 7;\n")
        f.write("// see its docstring), which the importer tree now matches after\n")
        f.write("// the rotation-sign verification flip. std.f32 cos/sin agreement\n")
        f.write("// was verified bit-exact across legs.\n")
        f.write("// UV streams are in the IMPORTER'S OUTPUT vertex order (the\n")
        f.write("// chunker remaps idx [0,3,2,0,2,1] to [src0,src3,src2,src1] =\n")
        f.write("// TL,BL,BR,TR - same convention as the cube oracle).\n")
        quad_uv_src = [0, 0, 1, 0, 1, 1, 0, 1]
        f.write("pub const GTT_QUAD_UV: [f32; 8] = [" + ", ".join(lit_f32(x) for x in to_output_order(quad_uv_src)) + "]\n\n")
        emit_bytes(f, "GTT_KHR_OFF_GLB", khroff_glb)
        f.write("pub const GTT_KHR_OFF_UV: [f32; 8] = [" + ", ".join(lit_f32(x) for x in to_output_order(khroff_uv)) + "]\n\n")
        emit_bytes(f, "GTT_KHR_OFS_GLB", khrofs_glb)
        f.write("pub const GTT_KHR_OFS_UV: [f32; 8] = [" + ", ".join(lit_f32(x) for x in to_output_order(khrofs_uv)) + "]\n\n")
        emit_bytes(f, "GTT_KHR_ROT_GLB", khrrot_glb)
        f.write("pub const GTT_KHR_ROT_UV: [f32; 8] = [" + ", ".join(lit_f32(x) for x in to_output_order(khrrot_uv)) + "]\n\n")
        emit_bytes(f, "GTT_KHR_ROTSC_GLB", khrrsc_glb)
        f.write("pub const GTT_KHR_ROTSC_UV: [f32; 8] = [" + ", ".join(lit_f32(x) for x in to_output_order(khrrsc_uv)) + "]\n\n")
        emit_bytes(f, "GTT_KHR_ROTNEG_GLB", khrrotneg_glb)
        f.write("pub const GTT_KHR_ROTNEG_UV: [f32; 8] = [" + ", ".join(lit_f32(x) for x in to_output_order(khrrotneg_uv)) + "]\n\n")
        emit_bytes(f, "GTT_KHR_DEF_GLB", khrdef_glb)
        emit_bytes(f, "GTT_KHR_ES_GLB", khr_es_glb)
        f.write("pub const GTT_KHR_ES0_EMISSION: [f32; 3] = [" + ", ".join(lit_f32(x) for x in es0_em) + "]\n")
        f.write("pub const GTT_KHR_ES1_EMISSION: [f32; 3] = [" + ", ".join(lit_f32(x) for x in es1_em) + "]\n")
        f.write("pub const GTT_KHR_ES2_EMISSION: [f32; 3] = [" + ", ".join(lit_f32(x) for x in es2_em) + "]\n\n")
        emit_bytes(f, "GTT_KHR_UNLIT_GLB", khr_unlit_glb)
        emit_bytes(f, "GTT_KHR_ALL_GLB", khr_all_glb)
        f.write("pub const GTT_KHR_ALL_UV: [f32; 8] = [" + ", ".join(lit_f32(x) for x in to_output_order(khr_all_uv)) + "]\n")
        f.write("pub const GTT_KHR_ALL_EMISSION: [f32; 3] = [" + ", ".join(lit_f32(x) for x in khr_all_em) + "]\n\n")
        f.write("// ---- KHR rejection battery ----\n")
        f.write(f"pub const GTT_KRJ_N: u64 = {len(khr_rejects)}u64\n\n")
        for i, (name, data, code) in enumerate(khr_rejects):
            f.write(f"// case {i}: {name} -> code {code}\n")
            f.write(f'pub const GTT_KRJ{i}_NAME: str = "{name}"\n')
            f.write(f"pub const GTT_KRJ{i}_CODE: u64 = {code}u64\n")
            emit_bytes(f, f"GTT_KRJ{i}_BYTES", data)
        # ---- part 8: non-baseColor texture slots (stored + reported) ----
        f.write("// ---- non-baseColor texture slots (Arc A deepening part 8) ----\n")
        f.write("// The four remaining textureInfo slots (metallicRoughness /\n")
        f.write("// normal / occlusion / emissive) parse + resolve + report;\n")
        f.write("// NO render path honors them yet (the unlit precedent: data,\n")
        f.write("// not behavior). Image B is referenced by BOTH metallicRoughness\n")
        f.write("// and emissive - the cross-slot dedup witness (texs == 4, not 5).\n")
        f.write("// Expected resolution (material 0) is hand-computed below; the\n")
        f.write("// report contract is aggregate TEXTURE_SKIPPED(0) + four\n")
        f.write("// GLTF_R_SLOT_*_STORED(0) in MR/NRM/OCC/EMI order.\n")
        emit_bytes(f, "GTT_SLOT_GLB", slot_glb)
        f.write("pub const GTT_SLOT_TEXS_N: u64 = 4u64\n")
        f.write("pub const GTT_SLOT_BASE_TEX: i64 = 0i64\n")
        f.write("pub const GTT_SLOT_EXPECT_TEX: [i64; 4] = [1i64, 2i64, 3i64, 1i64]\n")
        f.write("pub const GTT_SLOT_EXPECT_TC: [u64; 4] = [0u64, 0u64, 1u64, 0u64]\n")
        f.write("pub const GTT_SLOT_EXPECT_SCALE: [f32; 4] = [" + ", ".join(lit_f32(x) for x in [1.0, 0.75, 1.0, 1.0]) + "]\n")
        f.write("pub const GTT_SLOT_EXPECT_STRENGTH: [f32; 4] = [" + ", ".join(lit_f32(x) for x in [1.0, 1.0, 0.5, 1.0]) + "]\n")
        f.write("pub const GTT_SLOT_REPORT_N: u64 = 5u64\n\n")
        f.write("// ---- slot rejection battery ----\n")
        f.write(f"pub const GTT_SRJ_N: u64 = {len(slot_rejects)}u64\n\n")
        for i, (name, data, code) in enumerate(slot_rejects):
            f.write(f"// case {i}: {name} -> code {code}\n")
            f.write(f'pub const GTT_SRJ{i}_NAME: str = "{name}"\n')
            f.write(f"pub const GTT_SRJ{i}_CODE: u64 = {code}u64\n")
            emit_bytes(f, f"GTT_SRJ{i}_BYTES", data)
        # ---- part 8: graceful-skip slot scene ----
        f.write("// ---- graceful-skip slot scene (part 8) ----\n")
        f.write("// NRM payload undecodable + OCC texture source-less: both skip\n")
        f.write("// gracefully (TEXTURE_SKIPPED, tex stays -1, NO SLOT_STORED);\n")
        f.write("// MR/EMI still store; EMI dedup-hits B. The skipped slots keep\n")
        f.write("// their parse-level params (scale/strength/texCoord verbatim).\n")
        emit_bytes(f, "GTT_SLOTB_GLB", slotb_glb)
        f.write("pub const GTT_SLOTB_TEXS_N: u64 = 2u64\n")
        f.write("pub const GTT_SLOTB_BASE_TEX: i64 = 0i64\n")
        f.write("pub const GTT_SLOTB_MR_TEX: i64 = 1i64\n")
        f.write("pub const GTT_SLOTB_EMI_TEX: i64 = 1i64\n")
        f.write("pub const GTT_SLOTB_REPORT_N: u64 = 5u64\n\n")

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  quad_glb={len(quad_glb)}B uri_glb={len(uri_glb)}B rejects={len(rejects)}")
    for name, _, code in rejects:
        print(f"    RJ {name} -> {code}")
    print(f"  KHR assets: off/ofs/rot/rotsc/def/es/unlit/all + {len(khr_rejects)} KHR rejects")
    print(f"  part-8 slots: slot_glb={len(slot_glb)}B slotb_glb={len(slotb_glb)}B + {len(slot_rejects)} slot rejects")
    for name, _, code in slot_rejects:
        print(f"    SRJ {name} -> {code}")
    print(f"    khrrot_uv={[repr(x) for x in khrrot_uv]}")
    print(f"    khrrsc_uv={[repr(x) for x in khrrsc_uv]}")
    print(f"    khrrotneg_uv={[repr(x) for x in khrrotneg_uv]}")
    for name, _, code in khr_rejects:
        print(f"    KHRJ {name} -> {code}")


if __name__ == "__main__":
    main()
