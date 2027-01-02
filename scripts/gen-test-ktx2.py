#!/usr/bin/env python3
"""Fixture generator for runtime/ktx2_decode_tests.blood (GPU texture
compression arc, wave W1 - KTX2 container parser).

Emits runtime/ktx2_test_data.blood: hand-built KTX2 containers with dummy
block payloads (the W1 parser NEVER interprets block CONTENTS, so fixtures
need NO encoder - dummy bytes of the right SIZE are sufficient ground truth)
plus a fail-closed refusal battery (malformed containers with their exact
expected KTX2_E_* codes).

Container layout (verified against KTX-Software's ktxint.h KTX_header2 +
checkheader.c + texture2.c; see runtime/ktx2_decode.blood's header notes):
  [ 0..12)  identifier AB 4B 54 58 20 32 30 BB 0D 0A 1A 0A
  [12..80)  header: vkFormat/typeSize/pixelWidth/pixelHeight/pixelDepth/
            layerCount/faceCount/levelCount/supercompressionScheme (u32 LE),
            dfd(off,len) u32 pair, kvd(off,len) u32 pair, sgd(off,len) u64 pair
  [80..)    level index: levelCount x 24B entries (byteOffset u64,
            byteLength u64, uncompressedByteLength u64), ENTRY ORDER = level
            order; IMAGE DATA appears in REVERSE level order (highest level
            first in the file, level 0 last).

Ground truth for every positive fixture is computed INDEPENDENTLY here by
the container writer itself (offsets/lengths/dims are known at build time -
never read back from the decoder's output).

ZSTD SUPERCOMPRESSION FIXTURES (arc 3 host-completion extension):
  The KTX 2.0 spec (ktxspec.adoc, supercompressionSchemes table) and
  KTX-Software main (ktx.h ktxSupercmpScheme, texture2.c, writer2.c) pin
  supercompressionScheme: 0 = none, 1 = BasisLZ, 2 = ZSTD, 3 = ZLIB.
  NOTE: the arc brief said "scheme == 1 (ZSTD)" - that is WRONG per the
  authoritative sources; ZSTD is scheme 2 (scheme 1 is BasisLZ). The
  parser accepts {0, 2}; 1/3/others refuse KTX2_E_FORMAT.
  Structure (verified, see runtime/ktx2_decode.blood's SUPERCOMPRESSION
  section): NO supercompression header/URI exists in the format; each mip
  level's image data is an INDEPENDENT ZSTD frame stored at the level
  index's byteOffset (byteLength = compressed size in file,
  uncompressedByteLength = inflated size); DFD/KVD stay uncompressed; SGD
  is forbidden for scheme 2; KTX-Software's writer packs frames densely
  with NO inter-frame alignment (writer2.c DeflateZstd).
  Frames here are produced by the SYSTEM zstd CLI (libzstd reference
  implementation, v1.6.0 on this machine) and SELF-VERIFIED by CLI
  decompression back to the ground-truth payload. The Blood tests then
  assert the parser's std.compress.zstd inflation matches the ground
  truth - a three-leg oracle (libzstd produces, Blood std inflates,
  Python knows the answer). Frame bytes are deterministic for a fixed
  libzstd version + default compression level; tests assert INFLATED
  content (never frame bytes), so regeneration under another libzstd
  version stays test-correct.

Regenerate (repo root):  python3 scripts/gen-test-ktx2.py
  (ZSTD fixtures additionally require the zstd CLI on PATH or at
   /opt/homebrew/bin/zstd.)
"""
import hashlib
import os
import shutil
import struct
import subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "runtime", "ktx2_test_data.blood")

IDENT = bytes([0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A])

# Error codes mirror runtime/ktx2_decode.blood's KTX2_E_* constants.
E_SIG = 1
E_TRUNC = 2
E_FORMAT = 3
E_TOOLARGE = 4
E_INDEX = 5
E_DFD = 6
E_ZSTD = 7

# System zstd CLI (libzstd reference implementation) for ZSTD fixture frames.
ZSTD_BIN = shutil.which("zstd") or ("/opt/homebrew/bin/zstd"
                                    if os.path.exists("/opt/homebrew/bin/zstd") else None)

# Pinned format table (vulkan_core.h v287 values): fmt -> (blk_w, blk_h, bpb)
FMT_BC7 = 145
FMT_ETC2_RGB8A1 = 149
FMT_ASTC_4x4 = 157
FMT_ASTC_8x8 = 171


def align4(n):
    return (n + 3) // 4 * 4


def block_bytes(fmt, w, h):
    """Exact level-image size: ceil(w/blk_w)*ceil(h/blk_h)*bytes_per_block."""
    blk_w, blk_h, bpb = {
        FMT_BC7: (4, 4, 16),
        FMT_ETC2_RGB8A1: (4, 4, 8),
        FMT_ASTC_4x4: (4, 4, 16),
        FMT_ASTC_8x8: (8, 8, 16),
    }[fmt]
    nbx = (w + blk_w - 1) // blk_w
    nby = (h + blk_h - 1) // blk_h
    return nbx * nby * bpb


def mip_dims(w, h, level):
    return max(1, w >> level), max(1, h >> level)


def dummy_blocks(level, n):
    """Deterministic dummy block payload (parser never interprets contents;
    the pattern makes element-wise data-copy comparisons meaningful)."""
    return bytes((level * 7 + i * 13) % 251 for i in range(n))


def build_ktx2(fmt, w, h, levels=None, *, kvd=b"", pad_between=0, dfd=None,
               type_size=None, scheme=0, pixel_depth=0, layer_count=0,
               face_count=1, level_count=None, dfd_total_override=None,
               dfd_len_override=None,
               sgd_off=0, sgd_len=0, tail=b""):
    """Hand-assemble a KTX2 container. Returns (bytes, truth) where truth is
    a dict with the INDEPENDENT ground truth the tests assert against:
      vk_format, w, h, level_count, block_w, block_h, bytes_per_block,
      levels: [(lw, lh, rebased_off, byte_len), ...] in level order.
    Levels are written in REVERSE order (highest first); `levels` defaults to
    the full mip chain down to 1x1."""
    if level_count is None:
        level_count = levels if levels is not None else _chain_len(w, h)
    if levels is None:
        levels = level_count
    # Format geometry (for truth only; the parser derives its own).
    blk = {
        FMT_BC7: (4, 4, 16),
        FMT_ETC2_RGB8A1: (4, 4, 8),
        FMT_ASTC_4x4: (4, 4, 16),
        FMT_ASTC_8x8: (8, 8, 16),
    }.get(fmt, (4, 4, 16))
    if type_size is None:
        type_size = blk[2]
    # DFD blob: minimal 16 bytes (totalSize + 12 zero bytes). The W1 parser
    # bounds-checks the DFD and verifies totalSize == dfdByteLength but does
    # NOT interpret its contents (pinned vkFormat table is the single source).
    if dfd is None:
        dfd = struct.pack("<I", 16) + b"\x00" * 12
    dfd_len = len(dfd) if dfd_len_override is None else dfd_len_override
    if dfd_total_override is not None:
        dfd = struct.pack("<I", dfd_total_override) + dfd[4:]
    # Layout: header(80) + index(24*L) + DFD [+pad] + KVD [+pad] + level data
    # (reverse order) + tail.
    idx_at = 80
    dfd_at = idx_at + 24 * level_count
    kvd_at = align4(dfd_at + dfd_len)
    data_at = align4(kvd_at + len(kvd))
    # Level images: highest level first. Compute sizes from dims.
    sizes = []
    for lv in range(level_count - 1, -1, -1):
        lw, lh = mip_dims(w, h, lv)
        sizes.append(block_bytes(fmt, lw, lh))
    offs = []
    cur = data_at
    for s in sizes:
        offs.append(cur)
        cur += s
        if pad_between:
            cur = align4(cur + pad_between)
    # Index entries in LEVEL order (entry i describes level i).
    index = b""
    for lv in range(level_count):
        # File position of level lv: sizes were laid out high->low.
        pos = level_count - 1 - lv
        index += struct.pack("<QQQ", offs[pos], sizes[pos], sizes[pos])
    header = IDENT
    header += struct.pack("<IIIIIIIII", fmt, type_size, w, h, pixel_depth,
                          layer_count, face_count, level_count, scheme)
    header += struct.pack("<II", dfd_at, dfd_len)
    kv_off = kvd_at if len(kvd) else 0
    header += struct.pack("<II", kv_off, len(kvd))
    header += struct.pack("<QQ", sgd_off, sgd_len)
    assert len(header) == 80
    body = header + index + dfd
    if kvd:
        body += kvd
    assert len(body) == data_at, "pre-level layout must end exactly at data_at"
    # Level data in reverse order with optional padding between levels.
    for pos in range(level_count):
        lv = level_count - 1 - pos
        if pos > 0 and pad_between:
            # Padding already accounted in offs; fill the gap explicitly.
            gap = offs[pos] - len(body)
            if gap > 0:
                body += b"\xAA" * gap
        body += dummy_blocks(lv, sizes[pos])
    body += tail
    out = body
    # Truth: rebased offsets. `offs` is in FILE order (highest level first),
    # so the first image in the file is offs[0]; level lv sits at file
    # position level_count-1-lv.
    first = offs[0]
    truth_levels = []
    for lv in range(level_count):
        pos = level_count - 1 - lv
        lw, lh = mip_dims(w, h, lv)
        truth_levels.append((lw, lh, offs[pos] - first, sizes[pos]))
    truth = {
        "vk_format": fmt,
        "w": w,
        "h": h,
        "level_count": level_count,
        "block_w": blk[0],
        "block_h": blk[1],
        "bytes_per_block": blk[2],
        "levels": truth_levels,
    }
    return out, truth


def _chain_len(w, h):
    n = 1
    d = max(w, h)
    while d > 1:
        d //= 2
        n += 1
    return n


def zstd_frame(data):
    """Compress one level payload with the system zstd CLI (libzstd reference
    implementation) and SELF-VERIFY by decompressing it back element-wise
    (catches CLI misuse). Deterministic for fixed input + libzstd version +
    default compression level."""
    if ZSTD_BIN is None:
        raise RuntimeError("zstd CLI not found - required for ZSTD-supercompressed fixtures")
    r = subprocess.run([ZSTD_BIN, "-q", "-c"], input=data, capture_output=True)
    if r.returncode != 0:
        raise RuntimeError("zstd compress failed: " + r.stderr.decode(errors="replace"))
    frame = r.stdout
    r2 = subprocess.run([ZSTD_BIN, "-q", "-d", "-c"], input=frame, capture_output=True)
    if r2.returncode != 0 or r2.stdout != data:
        raise RuntimeError("zstd self-verify failed (CLI round-trip mismatch)")
    return frame


def high_entropy(n):
    """Deterministic high-entropy payload (sha256 chain): incompressible, so
    the ZSTD frame comes out LARGER than the payload - exercises that the
    parser does NOT require byteLength <= uncompressedByteLength (legitimate
    for small/incompressible levels; KTX-Software's writer notes the same)."""
    out = b""
    h = hashlib.sha256(b"ktx2-zstd-fixture-seed")
    while len(out) < n:
        out += h.digest()
        h = hashlib.sha256(h.digest())
    return out[:n]


def build_ktx2_zstd(fmt, w, h, *, payloads=None, kvd=b"", gap_between=0,
                    level_count=None, tail=b"", scheme=2):
    """Hand-assemble a ZSTD-SUPERCOMPRESSED KTX2 container (scheme 2).

    Structure (verified against the KTX 2.0 spec + KTX-Software main - see
    this module's docstring and runtime/ktx2_decode.blood):
      - header / level index / DFD / KVD layout identical to scheme 0;
      - each level's image data is an INDEPENDENT ZSTD frame at the level
        index's byteOffset; byteLength = compressed size in file,
        uncompressedByteLength = inflated size (they DIFFER here - the
        equality rule is scheme-0-only);
      - frames are packed densely in FILE order (highest level first),
        mirroring KTX-Software's writer (no inter-frame alignment);
        `gap_between` inserts optional filler between frames (legal:
        readers seek to exact offsets);
      - DFD/KVD are NOT compressed; SGD forbidden for scheme 2.
    Returns (bytes, truth) where truth additionally carries:
      scheme, levels: [(lw, lh, inf_off, inf_len), ...] in level order with
      inf_off indexing the concatenated INFLATED region (file order, highest
      level first, contiguous, no padding), and inflated: the region bytes
      themselves (the independent ground truth the tests compare against)."""
    if level_count is None:
        level_count = _chain_len(w, h)
    blk = {
        FMT_BC7: (4, 4, 16),
        FMT_ETC2_RGB8A1: (4, 4, 8),
        FMT_ASTC_4x4: (4, 4, 16),
        FMT_ASTC_8x8: (8, 8, 16),
    }.get(fmt, (4, 4, 16))
    type_size = blk[2]
    if payloads is None:
        payloads = [dummy_blocks(lv, block_bytes(fmt, *mip_dims(w, h, lv)))
                    for lv in range(level_count)]
    else:
        assert len(payloads) == level_count, "payloads must cover every level"
    # DFD blob: minimal 16 bytes (same as scheme 0; contents uninterpreted).
    dfd = struct.pack("<I", 16) + b"\x00" * 12
    idx_at = 80
    dfd_at = idx_at + 24 * level_count
    kvd_at = align4(dfd_at + len(dfd))
    data_at = align4(kvd_at + len(kvd))
    # Frames in FILE order (highest level first), dense or gapped.
    frame_list = []  # (file_offset, frame_bytes) per file position
    cur = data_at
    for pos in range(level_count):
        lv = level_count - 1 - pos
        fr = zstd_frame(payloads[lv])
        frame_list.append((cur, fr))
        cur += len(fr)
        if pos < level_count - 1 and gap_between:
            cur = align4(cur + gap_between)
    # Index entries in LEVEL order (entry i describes level i).
    index = b""
    for lv in range(level_count):
        pos = level_count - 1 - lv
        off, fr = frame_list[pos]
        index += struct.pack("<QQQ", off, len(fr), len(payloads[lv]))
    header = IDENT
    header += struct.pack("<IIIIIIIII", fmt, type_size, w, h, 0, 0, 1,
                          level_count, scheme)
    header += struct.pack("<II", dfd_at, len(dfd))
    kv_off = kvd_at if len(kvd) else 0
    header += struct.pack("<II", kv_off, len(kvd))
    header += struct.pack("<QQ", 0, 0)
    assert len(header) == 80
    body = header + index + dfd
    if kvd:
        body += kvd
    # Alignment padding between the KVD end and the first frame (real files
    # carry filler here; readers seek frames by exact offset).
    if len(body) < data_at:
        body += b"\x00" * (data_at - len(body))
    assert len(body) == data_at, "pre-frame layout must end exactly at data_at"
    for pos in range(level_count):
        if pos > 0 and gap_between:
            gap = frame_list[pos][0] - len(body)
            if gap > 0:
                body += b"\xAA" * gap
        body += frame_list[pos][1]
    body += tail
    # Truth: the inflated region = payloads in FILE order (highest level
    # first), contiguous. Per-level offsets follow the SAME file-order walk
    # the parser's inflation loop uses (file position pos holds level
    # level_count-1-pos).
    inf_region = b"".join(payloads[level_count - 1 - pos]
                          for pos in range(level_count))
    inf_off_fileorder = []
    cur = 0
    for pos in range(level_count):
        inf_off_fileorder.append(cur)
        cur += len(payloads[level_count - 1 - pos])
    truth_levels = []
    for lv in range(level_count):
        pos = level_count - 1 - lv
        lw, lh = mip_dims(w, h, lv)
        truth_levels.append((lw, lh, inf_off_fileorder[pos], len(payloads[lv])))
    truth = {
        "vk_format": fmt,
        "w": w,
        "h": h,
        "level_count": level_count,
        "block_w": blk[0],
        "block_h": blk[1],
        "bytes_per_block": blk[2],
        "scheme": scheme,
        "levels": truth_levels,
        "inflated": inf_region,
    }
    return body, truth


def mutate(data, at, fmt, value):
    """Overwrite a little-endian field at byte offset `at`."""
    return data[:at] + struct.pack(fmt, value) + data[at + struct.calcsize(fmt):]


def patch_u32(data, at, value):
    return mutate(data, at, "<I", value)


def patch_u64(data, at, value):
    return mutate(data, at, "<Q", value)


# Field offsets inside the fixed header (after the 12-byte identifier).
OFF_VKFORMAT = 12
OFF_TYPESIZE = 16
OFF_PW = 20
OFF_PH = 24
OFF_PD = 28
OFF_LAYER = 32
OFF_FACE = 36
OFF_LEVELCOUNT = 40
OFF_SCHEME = 44
OFF_DFD_OFF = 48
OFF_DFD_LEN = 52
OFF_KVD_OFF = 56
OFF_KVD_LEN = 60
OFF_SGD_OFF = 64
OFF_SGD_LEN = 72
IDX_AT = 80


def idx_entry(data, level):
    """Return (off_at, len_at, ulen_at) of a level-index entry."""
    at = IDX_AT + level * 24
    return at, at + 8, at + 16


def main():
    lines = []
    ap = lines.append
    ap("// --------------------------------------------------------------------")
    ap("// GENERATED FILE - DO NOT EDIT BY HAND.")
    ap("// Regenerate (repo root):  python3 scripts/gen-test-ktx2.py")
    ap("//")
    ap("// Fixture constants for runtime/ktx2_decode_tests.blood (GPU texture")
    ap("// compression arc, wave W1 - KTX2 container parser). Containers are")
    ap("// hand-built with DUMMY block payloads (the parser never interprets")
    ap("// block contents, so no encoder is needed); ground truth is computed")
    ap("// INDEPENDENTLY by the generator's container writer. Rejection cases")
    ap("// carry their exact expected KTX2_E_* code.")
    ap("// --------------------------------------------------------------------")
    ap("")
    ap("namespace niubee.runtime")
    ap("")

    def emit_const(name, data):
        ap(f"pub const {name}: [u8; {len(data)}] = [")
        for i in range(0, len(data), 20):
            row = ", ".join(f"0x{b:02X}" for b in data[i:i + 20])
            ap(f"    {row},")
        ap("]")
        ap("")

    def emit_truth(prefix, truth):
        ap(f"pub const {prefix}_VKFORMAT: u64 = {truth['vk_format']}u64")
        ap(f"pub const {prefix}_W: u64 = {truth['w']}u64")
        ap(f"pub const {prefix}_H: u64 = {truth['h']}u64")
        ap(f"pub const {prefix}_LEVEL_COUNT: u64 = {truth['level_count']}u64")
        ap(f"pub const {prefix}_BLOCK_W: u64 = {truth['block_w']}u64")
        ap(f"pub const {prefix}_BLOCK_H: u64 = {truth['block_h']}u64")
        ap(f"pub const {prefix}_BPB: u64 = {truth['bytes_per_block']}u64")
        for i, (lw, lh, off, ln) in enumerate(truth["levels"]):
            ap(f"pub const {prefix}_L{i}_W: u64 = {lw}u64")
            ap(f"pub const {prefix}_L{i}_H: u64 = {lh}u64")
            ap(f"pub const {prefix}_L{i}_OFF: u64 = {off}u64")
            ap(f"pub const {prefix}_L{i}_LEN: u64 = {ln}u64")
        ap("")

    def emit_truth_zstd(prefix, truth):
        # Scheme-2 additions: the scheme value, per-level uncompressedByteLength
        # (the parser records byte_len = ulen for supercompressed levels), and
        # the full expected INFLATED region (file order, highest level first,
        # contiguous) - the independent ground truth for data comparisons.
        ap(f"pub const {prefix}_SCHEME: u64 = {truth['scheme']}u64")
        for i, (_lw, _lh, _off, ln) in enumerate(truth["levels"]):
            ap(f"pub const {prefix}_L{i}_ULEN: u64 = {ln}u64")
        emit_const(f"{prefix}_INFLATED", truth["inflated"])

    # ---- Positive fixtures --------------------------------------------
    # 1. BC7 8x8, full 4-level chain (8x8, 4x4, 2x2, 1x1).
    bc7, t = build_ktx2(FMT_BC7, 8, 8)
    emit_const("KTX2T_BC7_8X8_4LVL_FILE", bc7)
    emit_truth("KTX2T_BC7_8X8_4LVL", t)

    # 2. ASTC 8x8 blocks, 4x4 base, 2-level chain (4x4, 2x2).
    astc8, t = build_ktx2(FMT_ASTC_8x8, 4, 4, levels=2)
    emit_const("KTX2T_ASTC8_4X4_2LVL_FILE", astc8)
    emit_truth("KTX2T_ASTC8_4X4_2LVL", t)

    # 3. ETC2 RGB8A1, 16x8, single level (typeSize 8, 8 B/block).
    etc2, t = build_ktx2(FMT_ETC2_RGB8A1, 16, 8, levels=1)
    emit_const("KTX2T_ETC2_16X8_1LVL_FILE", etc2)
    emit_truth("KTX2T_ETC2_16X8_1LVL", t)

    # 4. BC7 4x4 single level WITH a KVDS blob (skip-by-offset path).
    bc7kvd, t = build_ktx2(FMT_BC7, 4, 4, levels=1, kvd=b"KTX2KVDA")
    emit_const("KTX2T_BC7_KVD_FILE", bc7kvd)
    emit_truth("KTX2T_BC7_KVD", t)

    # 5. ASTC 4x4 8x8 full 4-level chain with 4-byte padding between level
    #    images (exercises the alignment logic; offsets stay 4-aligned).
    astc4p, t = build_ktx2(FMT_ASTC_4x4, 8, 8, pad_between=4)
    emit_const("KTX2T_ASTC4_PADDED_FILE", astc4p)
    emit_truth("KTX2T_ASTC4_PADDED", t)

    # ---- ZSTD-supercompressed positives (scheme 2; arc 3 extension) ----
    # Z1: BC7 8x8 full 4-level chain, frames DENSE - the realistic toktx
    # layout (KTX-Software writer2.c DeflateZstd packs frames with NO
    # inter-frame alignment, so frame starts are generally NOT 4-aligned;
    # exercises that the alignment strengthening is scheme-0-only).
    z1, t = build_ktx2_zstd(FMT_BC7, 8, 8)
    emit_const("KTX2T_ZSTD_BC7_8X8_4LVL_FILE", z1)
    emit_truth("KTX2T_ZSTD_BC7_8X8_4LVL", t)
    emit_truth_zstd("KTX2T_ZSTD_BC7_8X8_4LVL", t)

    # Z2: ASTC 4x4 4x4 2-level WITH a KVD blob and 4-byte gaps between frames
    # (exercises KVD skip-by-offset under supercompression + that frames may
    # sit at arbitrary offsets with filler between them).
    z2, t = build_ktx2_zstd(FMT_ASTC_4x4, 4, 4, level_count=2,
                            kvd=b"KTX2ZSTDKV", gap_between=4)
    emit_const("KTX2T_ZSTD_ASTC_KVD_GAP_FILE", z2)
    emit_truth("KTX2T_ZSTD_ASTC_KVD_GAP", t)
    emit_truth_zstd("KTX2T_ZSTD_ASTC_KVD_GAP", t)

    # Z3: ETC2 RGB8A1 16x8 single level, high-entropy payload: the ZSTD frame
    # comes out LARGER than the payload (exercises that byteLength <=
    # uncompressedByteLength is NOT required - legitimate for small or
    # incompressible levels).
    z3, t = build_ktx2_zstd(FMT_ETC2_RGB8A1, 16, 8, level_count=1,
                            payloads=[high_entropy(64)])
    emit_const("KTX2T_ZSTD_ETC2_HIENTROPY_FILE", z3)
    emit_truth("KTX2T_ZSTD_ETC2_HIENTROPY", t)
    emit_truth_zstd("KTX2T_ZSTD_ETC2_HIENTROPY", t)

    # ---- Refusal battery ------------------------------------------------
    # Each case mutates a valid base container in exactly ONE way; the
    # expected code reflects the parser's documented priority chain.
    rj = []

    def rj_case(name, data, code, note):
        rj.append((name, data, code, note))

    # SIG family.
    rj_case("BAD_MAGIC", patch_u32(bc7, 0, 0x00000000), E_SIG,
            "identifier first dword corrupted")
    rj_case("EMPTY", b"", E_SIG, "zero-byte input")
    rj_case("SHORT_HEADER", bc7[:40], E_TRUNC, "magic ok, header truncated at 40B")

    # TRUNC family.
    rj_case("TRUNC_INDEX", bc7[:IDX_AT + 24], E_TRUNC,
            "header ok, level index cut mid-entry")

    # FORMAT family: format table + typeSize + supercompression dispatch.
    # CONTRACT SHIFT (ZSTD arc): scheme 2 (ZSTD per the KTX 2.0 spec /
    # KTX-Software ktx.h - NOT 1, which is BasisLZ) is now ACCEPTED. The
    # SCHEME_ZSTD fixture below declares scheme 2 on an UNCOMPRESSED payload,
    # so it now exercises "scheme 2 with a non-ZSTD frame" -> E_ZSTD (the
    # inflation leg refuses). Scheme 1 (BasisLZ), 3 (ZLIB), vendor ranges and
    # reserved values still refuse E_FORMAT at the dispatch gate.
    rj_case("UNKNOWN_FORMAT", patch_u32(bc7, OFF_VKFORMAT, 999), E_FORMAT,
            "vkFormat outside the pinned table")
    rj_case("TYPESIZE_MISMATCH", patch_u32(bc7, OFF_TYPESIZE, 8), E_FORMAT,
            "BC7 (needs typeSize 16) declares typeSize 8")
    rj_case("SCHEME_BASISLZ", patch_u32(bc7, OFF_SCHEME, 1), E_FORMAT,
            "supercompressionScheme=1 (BasisLZ - not supported, refuses)")
    rj_case("SCHEME_ZSTD", patch_u32(bc7, OFF_SCHEME, 2), E_ZSTD,
            "scheme=2 (ZSTD) declared but level payloads are NOT ZSTD frames")
    rj_case("SCHEME_ZLIB", patch_u32(bc7, OFF_SCHEME, 3), E_FORMAT,
            "supercompressionScheme=3 (ZLIB - not supported, refuses)")
    rj_case("SCHEME_VENDOR_RANGE", patch_u32(bc7, OFF_SCHEME, 0x10000), E_FORMAT,
            "supercompressionScheme=0x10000 (vendor range - refuses)")

    # FORMAT family: dimension sanity.
    rj_case("ZERO_WIDTH", patch_u32(bc7, OFF_PW, 0), E_FORMAT, "pixelWidth=0")
    rj_case("DEPTH_3D", patch_u32(bc7, OFF_PD, 1), E_FORMAT,
            "pixelDepth=1 (v1 is 2D-only)")
    rj_case("LAYER_ARRAY", patch_u32(bc7, OFF_LAYER, 2), E_FORMAT,
            "layerCount=2 (array textures refuse)")
    rj_case("CUBE_FACES", patch_u32(bc7, OFF_FACE, 6), E_FORMAT,
            "faceCount=6 (cube maps refuse)")

    # FORMAT family: level-count sanity.
    rj_case("LEVELCOUNT_ZERO", patch_u32(bc7, OFF_LEVELCOUNT, 0), E_FORMAT,
            "levelCount=0 (no explicit chain)")
    rj_case("LEVELCOUNT_33", patch_u32(bc7, OFF_LEVELCOUNT, 33), E_FORMAT,
            "levelCount=33 (> 32 cap)")
    rj_case("LEVELCOUNT_TOO_MANY", patch_u32(bc7, OFF_LEVELCOUNT, 5), E_FORMAT,
            "8x8 base cannot carry 5 levels (1<<4 > 8)")

    # TOOLARGE family.
    tl_hdr = IDENT + struct.pack("<IIIIIIIII", FMT_BC7, 16, 8192, 4096, 0, 0, 1, 1, 0)
    tl_hdr += struct.pack("<II", 0, 0) + struct.pack("<II", 0, 0) + struct.pack("<QQ", 0, 0)
    rj_case("TOOLARGE", tl_hdr, E_TOOLARGE, "8192x4096 = 32Mi px > 16Mi cap")

    # DFD family.
    rj_case("DFD_MISSING", patch_u32(bc7, OFF_DFD_OFF, 0), E_DFD,
            "dfdByteOffset=0 (DFD absent)")
    rj_case("DFD_SMALL", patch_u32(bc7, OFF_DFD_LEN, 8), E_DFD,
            "dfdByteLength=8 (< 16)")
    dfd_at = struct.unpack("<I", bc7[OFF_DFD_OFF:OFF_DFD_OFF + 4])[0]
    rj_case("DFD_TOTALSIZE_MISMATCH", patch_u32(bc7, dfd_at, 999), E_DFD,
            "DFD embedded totalSize (999) != dfdByteLength (16)")

    # INDEX family: blob bounds.
    n = len(bc7)
    rj_case("DFD_OOB", patch_u32(bc7, OFF_DFD_OFF, n + 50), E_INDEX,
            "DFD offset past EOF")
    rj_case("KVD_OOB", patch_u32(bc7, OFF_KVD_OFF, n + 50), E_INDEX,
            "KVD offset past EOF")
    rj_case("SGD_OOB", patch_u64(bc7, OFF_SGD_OFF, 1 << 40), E_INDEX,
            "SGD offset past EOF")

    # INDEX family: level-entry bounds.
    o0, l0, u0 = idx_entry(bc7, 0)
    rj_case("LEVEL_OOB", patch_u64(bc7, o0, n + 100), E_INDEX,
            "level-0 byteOffset past EOF")
    rj_case("LEVEL_LEN_PAST_EOF", patch_u64(bc7, l0, 1 << 40), E_INDEX,
            "level-0 byteLength past EOF (ulen patched too)")
    # NOTE: LEVEL_LEN_PAST_EOF patches only byteLength; the ulen-match check
    # runs AFTER the bounds check, so bounds fires first regardless.

    # INDEX family: overlap / rebase underflow / escape level-0 end.
    # 2-level base: L1 (16B) first in file at 128, L0 (64B) at 144, EOF 208.
    two, _ = build_ktx2(FMT_BC7, 8, 8, levels=2)
    o1, l1, u1 = idx_entry(two, 1)
    o0t, l0t, u0t = idx_entry(two, 0)
    # Overlap: point level 0 eight bytes INTO level 1's image.
    ov = patch_u64(two, o0t, 136)
    rj_case("LEVELS_OVERLAP", ov, E_INDEX,
            "level-0 range starts inside level-1's image")
    # Rebase underflow: push the FIRST-in-file entry's offset past level 0's.
    uf = patch_u64(two, o1, 160)
    rj_case("REBASE_UNDERFLOW", uf, E_INDEX,
            "highest-level offset above another entry's (rebase underflow)")
    # Escape level-0 end: trailing bytes + an extended level-1 length.
    esc_base, _ = build_ktx2(FMT_BC7, 8, 8, levels=2, tail=b"\x00" * 16)
    o1e, l1e, u1e = idx_entry(esc_base, 1)
    # Level-1 range stretched over the trailing junk past level-0's end
    # (data_end stays 80; 96 > 80 -> containment fires before overlap).
    esc = patch_u64(esc_base, l1e, 96)
    esc = patch_u64(esc, u1e, 96)
    rj_case("ESCAPES_LEVEL0_END", esc, E_INDEX,
            "level-1 range extends past level-0's end (trailing junk)")

    # INDEX family: alignment + exact block-multiple size + ulen match.
    # Unaligned start: shift the padded fixture's middle level by +1 into
    # its padding (no overlap: padding absorbs the shift).
    unp = patch_u64(astc4p, idx_entry(astc4p, 1)[0],
                    struct.unpack("<Q", astc4p[idx_entry(astc4p, 1)[0]:idx_entry(astc4p, 1)[0] + 8])[0] + 1)
    rj_case("UNALIGNED_LEVEL_START", unp, E_INDEX,
            "level-1 byteOffset not 4-aligned")
    # Non-block-multiple length: BC7 level-0 length 64 -> 12 (exact-size
    # check fires; containment still passes because 12 shrinks the range).
    nm = patch_u64(bc7, l0, 12)
    nm = patch_u64(nm, u0, 12)
    rj_case("LEVEL_LEN_NOT_BLOCK_MULTIPLE", nm, E_INDEX,
            "BC7 level-0 byteLength 12 (not a 16-byte block multiple)")
    # ulen mismatch: byteLength kept, uncompressedByteLength tampered.
    um = patch_u64(bc7, u0, 63)
    rj_case("ULEN_MISMATCH", um, E_INDEX,
            "uncompressedByteLength != byteLength (scheme 0)")

    # INDEX family: KVD / SGD rules.
    rj_case("KVD_NONZERO_OFF_ZERO_LEN", patch_u32(bc7kvd, OFF_KVD_LEN, 0), E_INDEX,
            "KVD length zeroed but offset kept")
    rj_case("KVD_MISADJACENT", patch_u32(bc7kvd, OFF_KVD_OFF,
                                         struct.unpack("<I", bc7kvd[OFF_KVD_OFF:OFF_KVD_OFF + 4])[0] + 4),
            E_INDEX, "KVD not at align4(DFD end)")
    rj_case("SGD_NONZERO_LEN", patch_u64(bc7, OFF_SGD_LEN, 16), E_INDEX,
            "SGD payload present with scheme 0 (forbidden)")
    rj_case("SGD_NONZERO_OFF_ZERO_LEN", patch_u64(bc7, OFF_SGD_OFF, 8), E_INDEX,
            "SGD offset nonzero with zero length")

    # ---- ZSTD refusals (scheme 2; arc 3 extension) ----
    # Base: the dense BC7 4-level ZSTD fixture (z1 above). Each case mutates
    # it in exactly ONE way; expected codes reflect the documented priority
    # chain (structural checks BEFORE the inflation leg).
    # Bad magic: corrupt level-0 frame's first 4 bytes. Level 0 is the LAST
    # frame in file order, so every earlier frame inflates fine first - the
    # refusal proves the per-level inflation leg end-to-end.
    o_z0 = struct.unpack("<Q", z1[IDX_AT:IDX_AT + 8])[0]
    bm = z1[:o_z0] + bytes([0xDE, 0xAD, 0xBE, 0xEF]) + z1[o_z0 + 4:]
    rj_case("ZSTD_BAD_MAGIC", bm, E_ZSTD,
            "scheme 2, level-0 frame magic corrupted -> inflation refuses")
    # Truncated frame: level-0 byteLength halved (frame cut mid-stream; the
    # structural checks all pass on the shortened range, inflation refuses).
    l_z0 = struct.unpack("<Q", z1[IDX_AT + 8:IDX_AT + 16])[0]
    tr = patch_u64(z1, IDX_AT + 8, max(1, l_z0 // 2))
    rj_case("ZSTD_TRUNCATED_FRAME", tr, E_ZSTD,
            "scheme 2, level-0 frame truncated (byteLength halved)")
    # Zero-length frame: highest level's byteLength = 0 (empty input refuses;
    # zero-length ranges never trip the overlap check - verified by trace).
    zl = patch_u64(z1, IDX_AT + 3 * 24 + 8, 0)
    rj_case("ZSTD_ZERO_LEN_FRAME", zl, E_ZSTD,
            "scheme 2, highest-level byteLength=0 (empty frame refuses)")
    # ulen lie: level-0 payload compressed is only 32B but the index declares
    # ulen=64 (a valid block-multiple for 8x8 BC7) -> the exact-size check
    # passes, then the inflated length (32) disagrees with ulen (64).
    zlie, _ = build_ktx2_zstd(FMT_BC7, 8, 8,
                              payloads=[dummy_blocks(0, 32), dummy_blocks(1, 16),
                                        dummy_blocks(2, 16), dummy_blocks(3, 16)])
    ulie = patch_u64(zlie, idx_entry(zlie, 0)[2], 64)
    rj_case("ZSTD_ULEN_LIE", ulie, E_ZSTD,
            "scheme 2, frame inflates to 32B but ulen declares 64B")
    # SGD present with scheme 2 (forbidden - same rule as scheme 0; KTX-
    # Software texture2.c: SGD not allowed for NONE/ZSTD/ZLIB).
    rj_case("ZSTD_SGD_PRESENT", patch_u64(z1, OFF_SGD_LEN, 16), E_INDEX,
            "scheme 2 with SGD payload (forbidden)")
    # Overlapping frames: shift level-1's offset 8 bytes back into level-2's
    # frame tail (dense packing means level-2 ends exactly where level-1
    # begins). Structural overlap fires BEFORE the inflation leg.
    o_l1 = struct.unpack("<Q", z1[IDX_AT + 1 * 24:IDX_AT + 1 * 24 + 8])[0]
    ovz = patch_u64(z1, IDX_AT + 1 * 24, o_l1 - 8)
    rj_case("ZSTD_FRAMES_OVERLAP", ovz, E_INDEX,
            "scheme 2, level-1 frame shifted into level-2's range (overlap)")

    for name, data, code, note in rj:
        emit_const(f"KTX2T_RJ_{name}", data)
        ap(f"// {note}")
        ap(f"pub const KTX2T_RJ_{name}_CODE: u64 = {code}u64")
        ap("")

    with open(OUT, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"wrote {OUT} ({len(lines)} lines, {len(rj)} refusal cases, 8 positive fixtures)")


if __name__ == "__main__":
    main()
