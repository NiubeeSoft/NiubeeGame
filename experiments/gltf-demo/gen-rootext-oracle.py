#!/usr/bin/env python3
"""Top-level extensions-object battery generator (Arc A deepening part 6).

Closes the hole the KHR arc documented: the TOP-LEVEL "extensions" object
was neither parsed nor refused (silently ignored - an asset declaring
root-level extensions imported as if they were honored). The part-6 gate:
an EMPTY {} is accepted (no semantic content - mirrors the object-level
empty-extensions precedent and the top-level empty extensionsRequired-array
precedent); any NON-EMPTY content refuses GLTF_E_EXTENSION (17) because the
importer honors NO root-level extension (the curated KHR set attaches to
material/textureInfo objects only); non-object types refuse GLTF_E_FIELD (6,
the house container/type rule). Spec evidence: 5.17.18 defines glTF.
extensions as a legitimate container; 3.12 allows extensions on ANY glTF
object - the content is real, which is exactly why silently ignoring it was
the wrong default.

Assets: minimal node-only GLB scenes (a 4-byte BIN chunk + buffer 0 so the
buffer path is exercised; no meshes/accessors beyond what the animation-less
scene needs). RXA carries "extensions": {} (acceptance); RXC is the control
twin without the key (the two imports must be element-wise identical);
RXR0..RXR4 are the refusal battery (unknown name / curated-name-at-wrong-
site / well-formed-curated-payload-at-wrong-site / array / string).

Regenerate (repo root):
  <bundled python> experiments/gltf-demo/gen-rootext-oracle.py --emit-unit PATH
(no demo asset: the verification lives entirely in the unit-test block.)
"""
import json
import struct
import sys

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A  # 'JSON'
CHUNK_BIN = 0x004E4942   # 'BIN\0'

# Error codes mirror runtime/gltf_import.blood's GLTF_E_* constants.
E_FIELD = 6
E_EXTENSION = 17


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


def base_doc():
    """Minimal importable node-only scene (4-byte BIN chunk, buffer 0)."""
    return {
        "asset": {"version": "2.0", "generator": "niubee-gen-rootext-oracle"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "RootOnly"}],
        "buffers": [{"byteLength": 4}],
    }


def build(ext_value=None, omit=False):
    j = base_doc()
    if not omit:
        j["extensions"] = ext_value
    return glb_pack(j, b"\x00\x00\x00\x00")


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


def main():
    emit_unit = None
    if "--emit-unit" in sys.argv:
        emit_unit = sys.argv[sys.argv.index("--emit-unit") + 1]

    rxa = build({})                       # acceptance: empty object
    rxc = build(omit=True)                # control twin: no extensions key
    rxr0 = build({"FOO_unknown": {}})     # unknown name -> 17
    rxr1 = build({"KHR_materials_unlit": {}})  # curated name, WRONG site -> 17
    rxr2 = build({"KHR_texture_transform": {"offset": [1.0, 0.0]}})  # well-formed curated payload, wrong site -> 17
    rxr3 = build([])                      # array type -> 6
    rxr4 = build("not-an-object")         # string type -> 6

    ut = []
    ut.append("// ===========================================================================")
    ut.append("// GENERATED BLOCK - DO NOT EDIT BY HAND.")
    # R125 lesson: runtime/ files must never contain the experiments path
    # substring - name the generator by package, not full path.
    ut.append("// Produced by the gltf.demo package's gen-rootext-oracle.py generator")
    ut.append("// (top-level extensions-object battery, part 6). Regenerate: run the")
    ut.append("// generator with --emit-unit and diff this block against the fresh")
    ut.append("// output (deterministic: identical bytes).")
    ut.append("// ===========================================================================")
    ut.append("")
    ut.append("// RXA: root \"extensions\": {} - ACCEPTED (empty object: no semantic content).")
    ut.append(emit_bytes("RXA_GLB", rxa))
    ut.append("")
    ut.append("// RXC: the control twin WITHOUT the extensions key - the RXA/RXC imports")
    ut.append("// must be element-wise identical (the empty object changes nothing).")
    ut.append(emit_bytes("RXC_GLB", rxc))
    ut.append("")
    rejections = [
        ("root_ext_unknown_name", E_EXTENSION, rxr0),
        ("root_ext_curated_name_wrong_site", E_EXTENSION, rxr1),
        ("root_ext_wellformed_payload_wrong_site", E_EXTENSION, rxr2),
        ("root_ext_array_type", E_FIELD, rxr3),
        ("root_ext_string_type", E_FIELD, rxr4),
    ]
    for i, (name, code, data) in enumerate(rejections):
        ut.append("// case %d: %s -> code %d" % (i, name, code))
        ut.append("pub const RXR%d_NAME: str = \"%s\"" % (i, name))
        ut.append("pub const RXR%d_CODE: u64 = %du64" % (i, code))
        ut.append(emit_bytes("RXR%d_BYTES" % i, data))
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