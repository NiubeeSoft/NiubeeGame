#!/usr/bin/env python3
"""Oracle generator for the glTF texture-pipeline tests (Arc A deepening).

Emits runtime/gltf_tex_test_data.blood: textured-quad GLB scenes (Pillow-
encoded PNG payloads, analytically-known quadrant ground truth), their
data-URI / shared-texture / default-sampler / source-less variants, an
undecodable-payload fallback case, and a fail-closed rejection battery for
malformed texture references (GLTF_E_TEXTURE class + the buffer-mirrored URI
codes).

Regenerate (repo root):  python3 scripts/gen-test-gltf-tex.py
"""
import io
import json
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
E_EXT_URI = 19
E_DATA_URI = 20
E_TEXTURE = 28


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
    prim = {"mode": 0,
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

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  quad_glb={len(quad_glb)}B uri_glb={len(uri_glb)}B rejects={len(rejects)}")
    for name, _, code in rejects:
        print(f"    RJ {name} -> {code}")


if __name__ == "__main__":
    main()
