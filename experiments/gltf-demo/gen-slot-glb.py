#!/usr/bin/env python3
"""Demo asset generator for the part-8 witnesses (Arc A deepening):
non-baseColor texture slots + sparse strictly-increasing enforcement.
Emits experiments/gltf-demo/glb_slot_data.blood: GLB bytes + the demo's
INDEPENDENT witness constants.

GD7 slot scene (IMPORT-LEVEL ONLY - no render path honors a slot yet, the
unlit precedent: data, not behavior; so there is NO pixel leg and NO new BMP
hex line - the GD-series import-shape precedent applies):
  one quad material exercising every textureInfo slot:
    baseColorTexture         -> texture 0 (image A: quadrant PNG)
    metallicRoughnessTexture -> texture 1 (image B: magenta solid)
    normalTexture            -> texture 2 (image C: cyan solid), scale 0.75
    occlusionTexture         -> texture 3 (image D: orange solid),
                                strength 0.5, texCoord 1 (the STORE decision:
                                data-first, NOT refused)
    emissiveTexture          -> texture 1 (image B AGAIN - the cross-slot
                                dedup witness: B decodes ONCE, texs == 4)
  Expected resolution (material 0): base_tex=0; MR tex=1 tc=0, NRM tex=2
  tc=0 scale=0.75, OCC tex=3 tc=1 strength=0.5, EMI tex=1 (dedup hit).
  Reports: aggregate TEXTURE_SKIPPED(0) at parse + four GLTF_R_SLOT_*_STORED(0)
  at resolve in MR/NRM/OCC/EMI order.

GD7_REJECT_GLB: the slot scene with an OOR metallicRoughnessTexture ref ->
  refuses GLTF_E_TEXTURE (28) fail-closed (empty payloads incl. mat_slots).

Sparse enforcement assets (the part-5 leniency gap CLOSED; spec 3.6.2.3 +
schema A.2/A.3 "Indices MUST strictly increase"):
  GD7_SDEC_GLB  - sparse POSITION with DECREASING indices [2,0] -> refuses
                  GLTF_E_SPARSE (11).
  GD7_SDUP_GLB  - sparse POSITION with DUPLICATE indices [0,0] -> refuses
                  GLTF_E_SPARSE (11).
  GD7_SINC_GLB / GD7_SDEN_GLB - the ACCEPTANCE pair: sparse indices [0,2]
  (strictly increasing WITH a gap) vs the dense twin; the two imports must be
  ELEMENT-WISE IDENTICAL (the enforcement changes no valid-asset behavior).
  Quad geometry mirrors the runtime sparse pair: 4 verts, base carries
  [JUNK, p1, JUNK, p3] with JUNK = (9,9,9) distinctive fill, sparse.count 2
  replaces elements 0 and 2 (a dropped override would fire loudly).

Regenerate (repo root):  python3 experiments/gltf-demo/gen-slot-glb.py
"""
import io
import json
import os
import struct

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "glb_slot_data.blood")

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942

# Error codes mirror runtime/gltf_import.blood's GLTF_E_* constants.
E_TEXTURE = 28
E_SPARSE = 11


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


def quadrant_png():
    """4x4 RGBA quadrant pattern (same vocabulary as the runtime slot oracle:
    TL red, TR green, BL blue, BR yellow)."""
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


def solid_png(rgb):
    """4x4 RGBA solid-color PNG (distinct, decodable slot payloads)."""
    im = Image.new("RGBA", (4, 4), (rgb[0], rgb[1], rgb[2], 255))
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


# Quad geometry shared by the slot scene and the sparse pair (CCW from +Z,
# the engine's winding convention; identical to the runtime generators').
POS = [-1, 1, 0, 1, 1, 0, 1, -1, 0, -1, -1, 0]
NRM = [0, 0, 1] * 4
UV = [0, 0, 1, 0, 1, 1, 0, 1]
IDX = [0, 3, 2, 0, 2, 1]

# Sparse-pair quad (runtime-mirrored layout): base carries JUNK at the
# overridden slots so a dropped override fires loudly.
SP_QUAD_POS = [(-0.5, -0.5, 0.0), (0.5, -0.5, 0.0), (0.5, 0.5, 0.0), (-0.5, 0.5, 0.0)]
SP_QUAD_UV = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]
SP_QUAD_IDX = [0, 1, 2, 0, 2, 3]
SP_JUNK = (9.0, 9.0, 9.0)


def pack_f32_triples(triples):
    out = bytearray()
    for t in triples:
        out += struct.pack("<3f", *t)
    return bytes(out)


def pack_f32_pairs(pairs):
    out = bytearray()
    for p in pairs:
        out += struct.pack("<2f", *p)
    return bytes(out)


def pack_u16_stream(vals):
    out = bytearray()
    for v in vals:
        out += struct.pack("<H", v)
    return bytes(out)


def slot_scene(reject=False):
    """The GD7 slot scene. reject=True mutates the metallicRoughnessTexture
    ref OOR (the fail-closed witness); the base document is otherwise
    identical."""
    png_a = quadrant_png()
    png_b = solid_png((200, 40, 200))   # magenta - MR + EMI (shared)
    png_c = solid_png((40, 200, 200))   # cyan    - NRM
    png_d = solid_png((200, 120, 40))   # orange  - OCC
    bin_data = b""

    def align4():
        nonlocal bin_data
        pad = (-len(bin_data)) % 4
        bin_data += b"\x00" * pad

    align4()
    bv_pos = len(bin_data); bin_data += struct.pack("<%df" % len(POS), *POS)
    align4()
    bv_nrm = len(bin_data); bin_data += struct.pack("<%df" % len(NRM), *NRM)
    align4()
    bv_uv = len(bin_data); bin_data += struct.pack("<%df" % len(UV), *UV)
    align4()
    bv_idx = len(bin_data); bin_data += struct.pack("<%dH" % len(IDX), *IDX)
    align4()
    bv_a = len(bin_data); bin_data += png_a
    align4()
    bv_b = len(bin_data); bin_data += png_b
    align4()
    bv_c = len(bin_data); bin_data += png_c
    align4()
    bv_d = len(bin_data); bin_data += png_d
    mr_ref = {"index": 9} if reject else {"index": 1}
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-slot-glb"},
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
            {"buffer": 0, "byteOffset": bv_pos, "byteLength": len(POS) * 4},
            {"buffer": 0, "byteOffset": bv_nrm, "byteLength": len(NRM) * 4},
            {"buffer": 0, "byteOffset": bv_uv, "byteLength": len(UV) * 4},
            {"buffer": 0, "byteOffset": bv_idx, "byteLength": len(IDX) * 2},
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
                "metallicRoughnessTexture": mr_ref,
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


def sparse_scene(mode):
    """The sparse enforcement assets. mode: "dec" (decreasing [2,0]),
    "dup" (duplicate [0,0]), "inc" (increasing-with-gap [0,2] - the
    acceptance side), "den" (the dense twin of "inc")."""
    if mode == "den":
        base_pos = SP_QUAD_POS
    else:
        base_pos = [SP_JUNK, SP_QUAD_POS[1], SP_JUNK, SP_QUAD_POS[3]]
    pos_c = pack_f32_triples(base_pos)
    uv_c = pack_f32_pairs(SP_QUAD_UV)
    idx_c = pack_u16_stream(SP_QUAD_IDX)
    sp_idx_c = pack_u16_stream([0, 2])
    sp_val_c = pack_f32_triples([SP_QUAD_POS[0], SP_QUAD_POS[2]])
    chunks = [pos_c, uv_c, idx_c, sp_idx_c, sp_val_c]
    pos_acc = {"bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"}
    if mode == "dec":
        chunks[3] = pack_u16_stream([2, 0])
    elif mode == "dup":
        chunks[3] = pack_u16_stream([0, 0])
    if mode in ("dec", "dup", "inc"):
        pos_acc["sparse"] = {"count": 2,
                             "indices": {"bufferView": 3, "byteOffset": 0, "componentType": 5123},
                             "values": {"bufferView": 4, "byteOffset": 0}}
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-slot-glb"},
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
    return jobj, b"".join(chunks)


def emit_bytes(f, name, data):
    f.write(f"pub const {name}: [u8; {len(data)}] = [\n")
    line = []
    for b in data:
        line.append(f"0x{b:02X}")
        if len(line) == 20:
            f.write("    " + ", ".join(line) + ",\n")
            line = []
    if line:
        f.write("    " + ", ".join(line) + ",\n")
    f.write("]\n\n")


def main():
    j, b = slot_scene(reject=False)
    glb = glb_pack(j, b)
    jr, br = slot_scene(reject=True)
    glb_rej = glb_pack(jr, br)
    glb_dec = glb_pack(*sparse_scene("dec"))
    glb_dup = glb_pack(*sparse_scene("dup"))
    glb_inc = glb_pack(*sparse_scene("inc"))
    glb_den = glb_pack(*sparse_scene("den"))

    with open(OUT, "w") as f:
        f.write("// --------------------------------------------------------------------\n")
        f.write("// GENERATED FILE - DO NOT EDIT BY HAND.\n")
        f.write("// Regenerate (repo root):  python3 experiments/gltf-demo/gen-slot-glb.py\n")
        f.write("//\n")
        f.write("// Part-8 witness assets for experiments/gltf-demo (Arc A deepening):\n")
        f.write("// the GD7 non-baseColor-slot scene (IMPORT-LEVEL ONLY - no render\n")
        f.write("// path honors a slot yet, the unlit precedent: data, not behavior;\n")
        f.write("// no pixel leg, no new BMP hex line) + the sparse strictly-increasing\n")
        f.write("// enforcement assets (decreasing/duplicate refuse; the increasing\n")
        f.write("// pair imports element-wise identical to its dense twin).\n")
        f.write("// --------------------------------------------------------------------\n")
        f.write("\nnamespace gltf.demo\n\n")
        emit_bytes(f, "GD7_SCENE_GLB", glb)
        emit_bytes(f, "GD7_REJECT_GLB", glb_rej)
        f.write("pub const GD7_NODE_N: u64 = 1u64\n")
        f.write("pub const GD7_MESHREC_N: u64 = 1u64\n")
        f.write("pub const GD7_MAT_N: u64 = 1u64\n")
        f.write("pub const GD7_TEX_N: u64 = 4u64\n\n")
        f.write("// Hand-computed slot oracle (material 0; see the module docstring):\n")
        f.write("// image B is referenced by BOTH metallicRoughness and emissive -\n")
        f.write("// it decodes ONCE (texs == 4, not 5) and both slots share tex 1.\n")
        f.write("pub const GD7_SLOT_TEX: [i64; 4] = [1i64, 2i64, 3i64, 1i64]\n")
        f.write("pub const GD7_SLOT_TC: [u64; 4] = [0u64, 0u64, 1u64, 0u64]\n")
        f.write("pub const GD7_SLOT_SCALE: [f32; 4] = [" + ", ".join(f32lit(x) for x in [1.0, 0.75, 1.0, 1.0]) + "]\n")
        f.write("pub const GD7_SLOT_STRENGTH: [f32; 4] = [" + ", ".join(f32lit(x) for x in [1.0, 1.0, 0.5, 1.0]) + "]\n")
        f.write("pub const GD7_BASE_TEX: i64 = 0i64\n")
        f.write("pub const GD7_SLOT_REPORT_N: u64 = 4u64\n")
        f.write("pub const GD7_REJECT_CODE: u64 = %du64\n\n" % E_TEXTURE)
        emit_bytes(f, "GD7_SDEC_GLB", glb_dec)
        emit_bytes(f, "GD7_SDUP_GLB", glb_dup)
        emit_bytes(f, "GD7_SINC_GLB", glb_inc)
        emit_bytes(f, "GD7_SDEN_GLB", glb_den)
        f.write("pub const GD7_SPARSE_CODE: u64 = %du64\n" % E_SPARSE)

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  slot_glb={len(glb)}B reject={len(glb_rej)}B dec={len(glb_dec)}B dup={len(glb_dup)}B inc={len(glb_inc)}B den={len(glb_den)}B")


if __name__ == "__main__":
    main()