#!/usr/bin/env python3
"""Fixture generator for experiments/texcomp-demo (GPU texture compression
arc 3 wave W3 - integration + demo; r223 design spec section 6.4/section 7).

Emits hand-built KTX2 containers into experiments/texcomp-demo/assets/ that
the demo reads through std.sys.Fs.read and routes through BOTH asset seams
(asset_bundle + resource registry) into the W1 parser (runtime/ktx2_decode.blood)
and the corrected W2/W2.1 C seam (nh3d_set_slot_texture_compressed_3d).

Container layout discipline mirrors scripts/gen-test-ktx2.py (verified against
KTX-Software's ktxint.h / writer2.c): header(80) + level index(24B/level) +
minimal DFD(16) + KVD + level data in REVERSE order (highest level first).

FIXTURE SET:
  etc2_identity.ktx2    ETC2 RGB8A1 (vk 149), scheme 2 (ZSTD), 16x16, 1 level.
                        The LOAD-BEARING identity-witness content: each 4x4
                        block carries a payload whose decoded color was
                        EMPIRICALLY VERIFIED on this machine (W3 decode-
                        discovery probes tc_w3etc/tc_w3etc2, throwaway, /tmp):
                          TL red    [F8 00*7] -> (255,0,0)  a=255 UNIFORM
                          TR green  [00 F8*1 00*6] -> (0,255,0)
                          BL blue   [00 00 F8 00*5] -> (0,0,255)
                          BR yellow [F8 F8 00*6] -> (255,255,0)
                        Block-layout finding (probe-pinned, NOT standard-ETC1-
                        assumed): this machine's ETC2 path decodes R5=byte0[7:3],
                        G5=byte1[7:3], B5=byte2[7:3] with the 5-bit expansion
                        c8=(c5<<3)|(c5>>2); R5=G5=B5=31 -> 255 EXACT, so
                        red/green/blue/yellow hold at FULL 8-bit precision.
                        The all-0xFF reference decodes ~(64,64,64) gray NON-
                        uniform (reproduces the W2.1 finding) - NOT the bright
                        value a strict ETC1 baseline reading predicts - i.e. the
                        family path here behaves emulated/fallback-like (cf.
                        O-W3-c). The witnesses pin PAYLOAD-VERIFIED behavior,
                        never spec conformance.
  etc2_zstd_ratio.ktx2  ETC2, scheme 2, 40x40, 1 level, all-zero (flat) blocks.
                        File-level size-ratio witness only (NOT rendered):
                        flat payload -> tiny ZSTD frame; the ratio vs the
                        RGBA8-equivalent size is pinned shell-side.
  etc2_chain.ktx2       ETC2, scheme 0, 16x16, 3 levels (16/8/4), deterministic
                        dummy blocks. Multi-level level-array rebasing witness
                        (upload rc through the slot setter).
  bc7_synth.ktx2        BC7 (vk 145), scheme 0, 16x16, 1 level, dummy blocks.
                        Parse + size-ratio witness; render GATED (O-W3-c:
                        placement correct, sampling color fidelity unresolved).
  astc4_synth.ktx2      ASTC 4x4 (vk 157), scheme 0, 16x16, 1 level, dummy.
                        Parse + size-ratio witness; render GATED (O-W3-b:
                        sampling broken independent of placement).
  astc8_synth.ktx2      ASTC 8x8 (vk 171), scheme 0, 16x16, 1 level, dummy.
                        Parse + size-ratio witness; render GATED (O-W3-b).

ZSTD frames are produced by the SYSTEM zstd CLI (libzstd reference
implementation) and SELF-VERIFIED by CLI decompression back element-wise (the
gen-test-ktx2.py three-leg-oracle discipline). Frame bytes are deterministic
for a fixed libzstd version + default level; consumers assert INFLATED content
(never frame bytes), so regeneration under another libzstd version stays
correct.

Regenerate (repo root):  python3 scripts/gen-texcomp-demo-ktx2.py
  (requires the zstd CLI on PATH or at /opt/homebrew/bin/zstd.)
"""
import os
import shutil
import struct
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "experiments", "texcomp-demo", "assets")

IDENT = bytes([0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A])

# Pinned format table (vulkan_core.h values; mirrors runtime/ktx2_decode.blood
# and packages/niubee.host/texcomp_common.c - ONE source each side).
FMT_BC7 = 145
FMT_ETC2_RGB8A1 = 149
FMT_ASTC_4x4 = 157
FMT_ASTC_8x8 = 171

FMT_GEOM = {
    FMT_BC7: (4, 4, 16),
    FMT_ETC2_RGB8A1: (4, 4, 8),
    FMT_ASTC_4x4: (4, 4, 16),
    FMT_ASTC_8x8: (8, 8, 16),
}

ZSTD_BIN = shutil.which("zstd") or ("/opt/homebrew/bin/zstd"
                                    if os.path.exists("/opt/homebrew/bin/zstd") else None)


def align4(n):
    return (n + 3) // 4 * 4


def block_bytes(fmt, w, h):
    """Exact level-image size: ceil(w/blk_w)*ceil(h/blk_h)*bytes_per_block."""
    blk_w, blk_h, bpb = FMT_GEOM[fmt]
    nbx = (w + blk_w - 1) // blk_w
    nby = (h + blk_h - 1) // blk_h
    return nbx * nby * bpb


def rgba_equiv(fmt, w, h):
    """The RGBA8 size the compressed level replaces (4 bytes/texel)."""
    return w * h * 4


def dummy_blocks(seed, n):
    """Deterministic dummy block payload (the parser never interprets block
    CONTENTS; the pattern makes element-wise data-copy comparisons meaningful).
    Same idiom as gen-test-ktx2.py's dummy_blocks."""
    return bytes((seed * 7 + i * 13) % 251 for i in range(n))


def zstd_frame(data):
    """Compress one level payload with the system zstd CLI and SELF-VERIFY by
    decompressing it back element-wise (catches CLI misuse)."""
    if ZSTD_BIN is None:
        raise RuntimeError("zstd CLI not found - required for scheme-2 fixtures")
    r = subprocess.run([ZSTD_BIN, "-q", "-c"], input=data, capture_output=True)
    if r.returncode != 0:
        raise RuntimeError("zstd compress failed: " + r.stderr.decode(errors="replace"))
    frame = r.stdout
    r2 = subprocess.run([ZSTD_BIN, "-q", "-d", "-c"], input=frame, capture_output=True)
    if r2.returncode != 0 or r2.stdout != data:
        raise RuntimeError("zstd self-verify failed (CLI round-trip mismatch)")
    return frame


# ---------------------------------------------------------------------------
# Payload-verified identity content (probe tc_w3etc/tc_w3etc2, /tmp, throwaway;
# run on this machine against HEAD 3409b2f's libnh.dylib). See the module
# docstring for the block-layout finding + the non-standard-decode caveat.
# ---------------------------------------------------------------------------
QUAD_BLK = {
    "tl": bytes([0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]),  # (255,0,0)
    "tr": bytes([0x00, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]),  # (0,255,0)
    "bl": bytes([0x00, 0x00, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00]),  # (0,0,255)
    "br": bytes([0xF8, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]),  # (255,255,0)
}
QUAD_RGB = {"tl": (255, 0, 0), "tr": (0, 255, 0), "bl": (0, 0, 255), "br": (255, 255, 0)}


def quad_payload_16x16():
    """16x16 ETC2 level image: four 8x8-texel quadrants, each filled with its
    probe-verified uniform block payload. Block index = by*4 + bx (row-major).
    Quadrant q covers texels x in [qx0,qx0+8), y in [qy0,qy0+8) = blocks
    (bx in [qx0/4, qx0/4+2), by in [qy0/4, qy0/4+2))."""
    px = bytearray(128)
    for q, (qx0, qy0) in {"tl": (0, 0), "tr": (8, 0), "bl": (0, 8), "br": (8, 8)}.items():
        for by in range(qy0 // 4, qy0 // 4 + 2):
            for bx in range(qx0 // 4, qx0 // 4 + 2):
                off = (by * 4 + bx) * 8
                px[off:off + 8] = QUAD_BLK[q]
    return bytes(px)


def build_ktx2_scheme0(fmt, w, h, *, level_count=1, payloads=None):
    """Hand-assemble a scheme-0 (no supercompression) KTX2 container. Returns
    (bytes, truth). Levels written in REVERSE order (highest first); index
    entries in LEVEL order; byteLength == uncompressedByteLength (scheme-0
    equality rule). `payloads` optionally overrides per-level dummy data."""
    blk_w, blk_h, bpb = FMT_GEOM[fmt]
    type_size = bpb
    dfd = struct.pack("<I", 16) + b"\x00" * 12
    idx_at = 80
    dfd_at = idx_at + 24 * level_count
    kvd_at = align4(dfd_at + len(dfd))
    data_at = align4(kvd_at)
    # Level dims + sizes in LEVEL order (index lv -> dims[lv], sizes[lv]).
    dims = []
    for lv in range(level_count):
        dims.append((max(1, w >> lv), max(1, h >> lv)))
    sizes = [block_bytes(fmt, lw, lh) for (lw, lh) in dims]
    # File layout: highest level first. FILE position pos holds level
    # level_count-1-pos; fsizes[pos] is that level's size.
    fsizes = [sizes[level_count - 1 - pos] for pos in range(level_count)]
    offs = []
    cur = data_at
    for s in fsizes:
        offs.append(cur)
        cur += s
    index = b""
    for lv in range(level_count):
        pos = level_count - 1 - lv
        index += struct.pack("<QQQ", offs[pos], sizes[lv], sizes[lv])
    header = IDENT
    header += struct.pack("<IIIIIIIII", fmt, type_size, w, h, 0, 0, 1,
                          level_count, 0)
    header += struct.pack("<II", dfd_at, len(dfd))
    header += struct.pack("<II", 0, 0)          # KVD absent
    header += struct.pack("<QQ", 0, 0)          # SGD absent
    assert len(header) == 80
    body = header + index + dfd
    assert len(body) == data_at
    for pos in range(level_count):
        lv = level_count - 1 - pos
        payload = payloads[lv] if payloads is not None else dummy_blocks(lv, sizes[lv])
        assert len(payload) == sizes[lv], "payload size must equal the derived level size"
        body += payload
    first = offs[0]
    truth_levels = []
    for lv in range(level_count):
        pos = level_count - 1 - lv
        lw, lh = dims[lv]
        truth_levels.append((lw, lh, offs[pos] - first, sizes[lv]))
    truth = {
        "vk_format": fmt, "w": w, "h": h, "level_count": level_count,
        "block_w": blk_w, "block_h": blk_h, "bytes_per_block": bpb,
        "scheme": 0, "levels": truth_levels,
    }
    return body, truth


def build_ktx2_scheme2(fmt, w, h, *, payloads, level_count=1):
    """Hand-assemble a ZSTD-supercompressed (scheme 2) KTX2 container. Each
    level's image data is an INDEPENDENT ZSTD frame at the index's byteOffset;
    byteLength = compressed size, uncompressedByteLength = inflated size;
    frames packed densely in FILE order (highest level first). Returns
    (bytes, truth) with truth.levels carrying the REBASED offsets into the
    concatenated INFLATED region (the parser's contract)."""
    blk_w, blk_h, bpb = FMT_GEOM[fmt]
    dfd = struct.pack("<I", 16) + b"\x00" * 12
    idx_at = 80
    dfd_at = idx_at + 24 * level_count
    kvd_at = align4(dfd_at + len(dfd))
    data_at = align4(kvd_at)
    dims = [(max(1, w >> lv), max(1, h >> lv)) for lv in range(level_count)]
    sizes = [block_bytes(fmt, lw, lh) for (lw, lh) in dims]
    assert len(payloads) == level_count
    for lv in range(level_count):
        assert len(payloads[lv]) == sizes[lv], "payload size must equal the derived level size"
    # Frames in FILE order (highest level first), dense.
    frame_list = []
    cur = data_at
    for pos in range(level_count):
        lv = level_count - 1 - pos
        fr = zstd_frame(payloads[lv])
        frame_list.append((cur, fr))
        cur += len(fr)
    index = b""
    for lv in range(level_count):
        pos = level_count - 1 - lv
        off, fr = frame_list[pos]
        index += struct.pack("<QQQ", off, len(fr), sizes[lv])
    header = IDENT
    header += struct.pack("<IIIIIIIII", fmt, FMT_GEOM[fmt][2], w, h, 0, 0, 1,
                          level_count, 2)
    header += struct.pack("<II", dfd_at, len(dfd))
    header += struct.pack("<II", 0, 0)
    header += struct.pack("<QQ", 0, 0)
    assert len(header) == 80
    body = header + index + dfd
    assert len(body) == data_at
    for pos in range(level_count):
        body += frame_list[pos][1]
    # Truth: inflated region = payloads in FILE order (highest first),
    # contiguous; per-level rebased offsets follow the same file-order walk
    # the parser's inflation loop uses.
    inf_region = b"".join(payloads[level_count - 1 - pos] for pos in range(level_count))
    inf_offs = []
    cur = 0
    for pos in range(level_count):
        inf_offs.append(cur)
        cur += len(payloads[level_count - 1 - pos])
    truth_levels = []
    for lv in range(level_count):
        pos = level_count - 1 - lv
        lw, lh = dims[lv]
        truth_levels.append((lw, lh, inf_offs[pos], sizes[lv]))
    truth = {
        "vk_format": fmt, "w": w, "h": h, "level_count": level_count,
        "block_w": blk_w, "block_h": blk_h, "bytes_per_block": bpb,
        "scheme": 2, "levels": truth_levels, "inflated": inf_region,
    }
    return body, truth


def main():
    if ZSTD_BIN is None:
        print("ERROR: zstd CLI not found (needed for scheme-2 fixtures)", file=sys.stderr)
        return 1
    os.makedirs(OUT, exist_ok=True)
    written = []

    def emit(name, data):
        path = os.path.join(OUT, name)
        with open(path, "wb") as f:
            f.write(data)
        written.append((name, len(data)))

    # 1. Identity content: ETC2 16x16, scheme 2, probe-verified quadrant blocks.
    ident_payload = quad_payload_16x16()
    data, truth = build_ktx2_scheme2(FMT_ETC2_RGB8A1, 16, 16, payloads=[ident_payload])
    assert truth["inflated"] == ident_payload, "ZSTD round-trip ground truth mismatch"
    emit("etc2_identity.ktx2", data)

    # 2. File-level ZSTD ratio content: ETC2 40x40, scheme 2, flat zero blocks.
    ratio_payload = bytes(block_bytes(FMT_ETC2_RGB8A1, 40, 40))
    data, truth = build_ktx2_scheme2(FMT_ETC2_RGB8A1, 40, 40, payloads=[ratio_payload])
    assert truth["inflated"] == ratio_payload
    emit("etc2_zstd_ratio.ktx2", data)

    # 3. Multi-level chain: ETC2 16x16, scheme 0, 3 levels (16/8/4).
    data, truth = build_ktx2_scheme0(FMT_ETC2_RGB8A1, 16, 16, level_count=3)
    assert [l[3] for l in truth["levels"]] == [128, 32, 8], "chain level sizes"
    emit("etc2_chain.ktx2", data)

    # 4-6. Gated-family synthetics (parse + size-ratio only; renders gated).
    data, _ = build_ktx2_scheme0(FMT_BC7, 16, 16, level_count=1)
    emit("bc7_synth.ktx2", data)
    data, _ = build_ktx2_scheme0(FMT_ASTC_4x4, 16, 16, level_count=1)
    emit("astc4_synth.ktx2", data)
    data, _ = build_ktx2_scheme0(FMT_ASTC_8x8, 16, 16, level_count=1)
    emit("astc8_synth.ktx2", data)

    # Manifest (independent ground truth for the check script's arithmetic).
    print("texcomp-demo fixtures written to experiments/texcomp-demo/assets/:")
    for name, size in written:
        print(f"  {name}: {size} bytes")
    print("level-data sizes (scheme-0 style, per level):")
    print(f"  etc2_identity  L0=128   (RGBA8 equiv 1024 -> 8:1)")
    print(f"  etc2_chain     L0=128 L1=32 L2=8")
    print(f"  bc7_synth      L0=256   (RGBA8 equiv 1024 -> 4:1)")
    print(f"  astc4_synth    L0=256   (RGBA8 equiv 1024 -> 4:1)")
    print(f"  astc8_synth    L0=64    (RGBA8 equiv 1024 -> 16:1)")
    print(f"  etc2_zstd_ratio L0=800  (RGBA8 equiv 6400; file-level ratio pinned shell-side)")
    return 0


if __name__ == "__main__":
    sys.exit(main())