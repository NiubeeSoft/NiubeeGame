#!/usr/bin/env python3
"""Oracle generator for runtime/png_decode_tests.blood (Arc A texture pipeline).

Emits runtime/png_test_data.blood: Pillow-generated reference PNGs with
element-wise ground-truth RGBA bytes, hand-built structural witnesses
(split IDAT, explicit filter rows), and a fail-closed rejection battery
(malformed PNGs with their exact expected PNG_E_* codes).

Ground-truth canonical form (what png_decode must produce): every image
decodes to width*height RGBA8 rows, row-major, top row first:
  color type 0 (gray):    R=G=B=Y,            A=255 (or 0 on tRNS match)
  color type 2 (RGB):     pass-through,       A=255 (or 0 on tRNS match)
  color type 3 (palette): PLTE[3i..3i+3],     A=tRNS[i] or 255
  color type 4 (gray+A):  R=G=B=Y,            A=A
  color type 6 (RGBA):    pass-through
All mappings are exact integer ops; Pillow convert("RGBA") agrees by
construction for these inputs (no 16-bit, no interlace). Hand-built cases
carry an INDEPENDENT Python reconstruction as ground truth (never the
decoder's own output).

Regenerate (repo root):  python3 scripts/gen-test-png.py
"""
import io
import os
import random
import struct
import zlib

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "runtime", "png_test_data.blood")

# Error codes mirror runtime/png_decode.blood's PNG_E_* constants.
E_SIG = 1
E_TRUNC = 2
E_CRC = 3
E_IHDR = 4
E_FORMAT = 5
E_INFLATE = 6
E_SIZE = 7
E_CHUNK = 8
E_TOOLARGE = 9


def chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def chunk_raw(tag: bytes, data: bytes, crc: int) -> bytes:
    """Chunk with an EXPLICIT (possibly wrong) CRC - corruption witness."""
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc & 0xFFFFFFFF)


def build_png(width, height, color_type, bit_depth, rows, compression=0,
              filter_method=0, interlace=0, plte=None, trns=None,
              idat_chunks=1, extra_first=b"", last=b""):
    """Hand-assemble a PNG: rows = filtered scanlines (filter byte + data)."""
    raw = b"".join(rows)
    z = zlib.compressobj(6)
    comp = z.compress(raw) + z.flush()
    out = b"\x89PNG\r\n\x1a\n"
    out += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, bit_depth,
                                      color_type, compression, filter_method, interlace))
    out += extra_first
    if plte is not None:
        out += chunk(b"PLTE", plte)
    if trns is not None:
        out += chunk(b"tRNS", trns)
    n = len(comp)
    if idat_chunks <= 1:
        out += chunk(b"IDAT", comp)
    else:
        cuts = [n * i // idat_chunks for i in range(idat_chunks + 1)]
        for i in range(idat_chunks):
            seg = comp[cuts[i]:cuts[i + 1]]
            if seg:
                out += chunk(b"IDAT", seg)
    out += chunk(b"IEND", b"")
    out += last
    return out


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def recon_row(filt, cur, prev, w3):
    """Independent scanline-filter reconstruction (ground-truth side)."""
    out = bytearray(w3)
    bpp = 3
    for i in range(w3):
        left = out[i - bpp] if i >= bpp else 0
        up = prev[i]
        ul = prev[i - bpp] if i >= bpp else 0
        r = cur[i]
        if filt == 0:
            v = r
        elif filt == 1:
            v = (r + left) & 0xFF
        elif filt == 2:
            v = (r + up) & 0xFF
        elif filt == 3:
            v = (r + (left + up) // 2) & 0xFF
        else:
            v = (r + paeth(left, up, ul)) & 0xFF
        out[i] = v
    return out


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


def pil_png(im):
    buf = io.BytesIO()
    im.save(buf, "PNG")
    return buf.getvalue()


def main():
    refs = []   # (name, png, w, h, rgba_ground_truth)
    rejects = []  # (name, bytes, expected_code)

    # ---- 1. RGB gradient (color type 2, adaptive filters) ----
    im = Image.new("RGB", (16, 12))
    px = im.load()
    for y in range(12):
        for x in range(16):
            px[x, y] = (x * 16 % 256, y * 21 % 256, (x * 7 + y * 13) % 256)
    refs.append(("RGB_GRAD", pil_png(im), 16, 12, im.convert("RGBA").tobytes()))

    # ---- 2. RGBA quadrants with varied alpha (color type 6) ----
    im = Image.new("RGBA", (8, 8))
    px = im.load()
    for y in range(8):
        for x in range(8):
            if x < 4 and y < 4:
                px[x, y] = (255, 0, 0, 255)
            elif x >= 4 and y < 4:
                px[x, y] = (0, 255, 0, 128)
            elif x < 4:
                px[x, y] = (0, 0, 255, 64)
            else:
                px[x, y] = (255, 255, 0, 0)
    refs.append(("RGBA_QUAD", pil_png(im), 8, 8, im.convert("RGBA").tobytes()))

    # ---- 3. Palette (color type 3) ----
    pal = Image.new("P", (8, 6))
    flat = []
    for i in range(256):
        flat.append((i * 7 % 256, (255 - i) % 256, i * 3 % 256))
    pal.putpalette([c for t in flat for c in t])
    pp = pal.load()
    for y in range(6):
        for x in range(8):
            pp[x, y] = (x + y * 8) % 256
    refs.append(("PAL", pil_png(pal), 8, 6, pal.convert("RGBA").tobytes()))

    # ---- 4. Grayscale (color type 0) ----
    im = Image.new("L", (10, 6))
    px = im.load()
    for y in range(6):
        for x in range(10):
            px[x, y] = (x * 25 + y * 40) % 256
    refs.append(("GRAY", pil_png(im), 10, 6, im.convert("RGBA").tobytes()))

    # ---- 5. Gray+alpha (color type 4) ----
    im = Image.new("LA", (6, 4))
    px = im.load()
    for y in range(4):
        for x in range(6):
            px[x, y] = ((x * 60) % 256, (y * 90 + 30) % 256)
    refs.append(("LA", pil_png(im), 6, 4, im.convert("RGBA").tobytes()))

    # ---- 6. Noise RGB (forces Sub/Up/Average/Paeth selection) ----
    random.seed(1234)
    im = Image.new("RGB", (24, 18))
    px = im.load()
    for y in range(18):
        for x in range(24):
            px[x, y] = (random.randrange(256), random.randrange(256), random.randrange(256))
    refs.append(("NOISE", pil_png(im), 24, 18, im.convert("RGBA").tobytes()))

    # ---- 7. Large noise (capacity/perf witness: 96x96, ~27 KB IDAT) ----
    random.seed(99)
    im = Image.new("RGB", (96, 96))
    px = im.load()
    for y in range(96):
        for x in range(96):
            px[x, y] = (random.randrange(256), random.randrange(256), random.randrange(256))
    refs.append(("BIG", pil_png(im), 96, 96, im.convert("RGBA").tobytes()))

    # ---- 8. Palette + tRNS (per-index alpha) ----
    pal = Image.new("P", (6, 4))
    pal.putpalette([255, 0, 0, 0, 255, 0, 0, 0, 255, 10, 20, 30] + [0] * (256 * 3 - 12))
    pp = pal.load()
    for y in range(4):
        for x in range(6):
            pp[x, y] = (x + y) % 4
    pal.info["transparency"] = bytes([0, 128, 255, 0])
    refs.append(("PAL_TRNS", pil_png(pal), 6, 4, pal.convert("RGBA").tobytes()))

    # ---- 9. Grayscale + tRNS ----
    im = Image.new("L", (5, 3))
    im.putdata([(i * 53) % 256 for i in range(15)])
    im.info["transparency"] = (2 * 53) % 256  # the value at index 2
    refs.append(("GRAY_TRNS", pil_png(im), 5, 3, im.convert("RGBA").tobytes()))

    # ---- 10. RGB + tRNS (transparent color key) ----
    im = Image.new("RGB", (5, 2))
    im.putdata([(1, 2, 3), (9, 9, 9), (200, 100, 50), (9, 9, 9), (7, 7, 7),
                (0, 0, 0), (8, 8, 8), (9, 9, 9), (0, 1, 0), (255, 255, 255)])
    im.info["transparency"] = (9, 9, 9)
    refs.append(("RGB_TRNS", pil_png(im), 5, 2, im.convert("RGBA").tobytes()))

    # ---- 11. Hand-built: split IDAT assembly (3 chunks) ----
    rows = [b"\x00" + b"\xFF\x00\x00" * 4, b"\x00" + b"\x00\xFF\x00" * 4]
    png = build_png(4, 2, 2, 8, rows, idat_chunks=3)
    exp = bytearray()
    for row in (b"\xFF\x00\x00" * 4, b"\x00\xFF\x00" * 4):
        for i in range(0, 12, 3):
            exp += bytes([row[i], row[i + 1], row[i + 2], 255])
    refs.append(("SPLIT_IDAT", png, 4, 2, bytes(exp)))

    # ---- 12. Hand-built: ALL FIVE filter types, independent ground truth ----
    w, h = 6, 6
    w3 = w * 3
    base = bytes([(i * 31 + 7) % 256 for i in range(w3)])
    rows_src = [base,
                bytes([(i * 17 + 3) % 251 for i in range(w3)]),
                bytes([(255 - i * 11) % 256 for i in range(w3)]),
                bytes([(i * 91) % 199 for i in range(w3)]),
                bytes([(i * 13 + 200) % 256 for i in range(w3)]),
                bytes(range(w3))]
    filts = [0, 1, 2, 3, 4, 0]  # None, Sub, Up, Average, Paeth, None
    enc_rows = []
    prev = bytearray(w3)
    for fi in range(h):
        src = rows_src[fi]
        f = filts[fi]
        # ENCODE direction: stored byte = (raw - predictor) mod 256, where the
        # predictors read the RECONSTRUCTED neighbors (PNG spec). Filtering is
        # LOSSLESS, so reconstructed neighbors == the source rows themselves;
        # the ground truth below is therefore the original pixel data (fully
        # independent of any decoder).
        cur = bytearray(w3)
        for i in range(w3):
            left = src[i - 3] if i >= 3 else 0
            up = prev[i]
            ul = prev[i - 3] if i >= 3 else 0
            r = src[i]
            if f == 0:
                v = r
            elif f == 1:
                v = (r - left) & 0xFF
            elif f == 2:
                v = (r - up) & 0xFF
            elif f == 3:
                v = (r - (left + up) // 2) & 0xFF
            else:
                v = (r - paeth(left, up, ul)) & 0xFF
            cur[i] = v
        enc_rows.append(bytes([f]) + bytes(cur))
        prev = src
    png = build_png(w, h, 2, 8, enc_rows)
    exp = bytearray()
    for row in rows_src:
        for i in range(0, w3, 3):
            exp += bytes([row[i], row[i + 1], row[i + 2], 255])
    refs.append(("FILTERS", png, w, h, bytes(exp)))

    # ---- 13. Hand-built: 5-IDAT split (assembly stress) ----
    rows = [b"\x01" + bytes([(i * 5) % 256 for i in range(12)]) for _ in range(3)]
    png = build_png(4, 3, 2, 8, rows, idat_chunks=5)
    prev = bytearray(12)
    exp = bytearray()
    for r in rows:
        dec = recon_row(r[0], r[1:], prev, 12)
        prev = dec
        for i in range(0, 12, 3):
            exp += bytes([dec[i], dec[i + 1], dec[i + 2], 255])
    refs.append(("SPLIT5_IDAT", png, 4, 3, bytes(exp)))

    # =====================================================================
    # REJECTION BATTERY (name, bytes, expected code)
    # =====================================================================
    grad = refs[0][1]  # RGB gradient PNG as the mutation base

    def mutate(base_png, offset, xor=0xFF, set_byte=None):
        b = bytearray(base_png)
        if set_byte is not None:
            b[offset] = set_byte
        else:
            b[offset] ^= xor
        return bytes(b)

    def mutate_ihdr(png, offset, value):
        """Set an IHDR data byte AND repair the IHDR CRC - the mutation must
        reach the content class (FORMAT), not the CRC gate (which correctly
        fires first on an unrepaired mutation; probe lesson, round 1)."""
        b = bytearray(png)
        b[offset] = value
        # IHDR layout: len@8 type@12 data@16..28 crc@29..32; CRC covers
        # type+data = bytes [12, 29).
        crc = zlib.crc32(bytes(b[12:29])) & 0xFFFFFFFF
        b[29:33] = struct.pack(">I", crc)
        return bytes(b)

    def find_chunk(png, tag):
        i = 8
        while i < len(png):
            ln = struct.unpack(">I", png[i:i + 4])[0]
            t = png[i + 4:i + 8]
            if t == tag:
                return i, ln
            i += 12 + ln
        return None, None

    # 1. bad signature
    rejects.append(("BADSIG", b"\x89PNG\r\n\x1a\x0b" + grad[8:], E_SIG))
    # 2. too short for a signature
    rejects.append(("SHORT", grad[:4], E_SIG))
    # 3. truncated mid-IDAT
    rejects.append(("TRUNC_MID_IDAT", grad[:60], E_TRUNC))
    # 4. missing IEND
    rejects.append(("TRUNC_NO_IEND", grad[:-12], E_TRUNC))
    # 5. truncated before a CRC field
    i_at, ln = find_chunk(grad, b"IDAT")
    rejects.append(("TRUNC_CRC", grad[:i_at + 8 + ln], E_TRUNC))
    # 6. bad CRC on IHDR (flip a data byte, keep the stale CRC)
    rejects.append(("BAD_CRC_IHDR", mutate(grad, 16 + 4), E_CRC))
    # 7. bad CRC on IDAT
    rejects.append(("BAD_CRC_IDAT", mutate(grad, i_at + 8), E_CRC))
    # 8. IHDR not first (swap: PLTE-style junk chunk first)
    junk = chunk(b"vpAp", b"\x00\x00\x00\x01")
    rejects.append(("NO_IHDR_FIRST", b"\x89PNG\r\n\x1a\n" + junk + grad[8:], E_IHDR))
    # 9. duplicate IHDR (a chunk = 4 len + 4 type + 13 data + 4 crc = 25 bytes)
    ihdr_chunk = grad[8:8 + 25]
    rejects.append(("DUP_IHDR", grad[:8] + ihdr_chunk + ihdr_chunk + grad[8 + 25:], E_IHDR))
    # 10. 16-bit depth (IHDR data: width@16 height@20 bitdepth@24 colortype@25
    #     compression@26 filtermethod@27 interlace@28)
    rejects.append(("BITDEPTH_16", mutate_ihdr(grad, 24, 16), E_FORMAT))
    # 11. unsupported color type (5 is outside the v1 family {0,2,3,4,6})
    rejects.append(("COLORTYPE_5", mutate_ihdr(grad, 25, 5), E_FORMAT))
    # 12. interlaced
    rejects.append(("INTERLACE_1", mutate_ihdr(grad, 28, 1), E_FORMAT))
    # 13. bad compression method
    rejects.append(("COMPRESSION_1", mutate_ihdr(grad, 26, 1), E_FORMAT))
    # 14. bad filter method
    rejects.append(("FILTERMETHOD_1", mutate_ihdr(grad, 27, 1), E_FORMAT))
    # 15. zero width
    rejects.append(("ZERO_WIDTH", build_png(0, 4, 2, 8, [b"\x00" + b"\x00" * 12] * 4), E_FORMAT))
    # 16. palette color type without PLTE
    png_noplte = build_png(4, 2, 3, 8, [b"\x00" + b"\x00\x01" * 4] * 2)
    rejects.append(("PAL_MISSING", png_noplte, E_FORMAT))
    # 17. PLTE length not a multiple of 3
    rejects.append(("PAL_BADLEN", build_png(4, 2, 3, 8, [b"\x00" + b"\x00\x01" * 4] * 2,
                                            plte=b"\x00\x00\x00\x00"), E_FORMAT))
    # 18. palette index out of range (2-entry PLTE, index 5 used)
    rejects.append(("PAL_IDX_OOR", build_png(4, 1, 3, 8, [b"\x00" + b"\x05\x00\x00\x00"],
                                             plte=b"\xFF\x00\x00\x00\xFF\x00"), E_FORMAT))
    # 19. tRNS longer than the palette entry count
    rejects.append(("TRNS_WRONGLEN", build_png(4, 1, 3, 8, [b"\x00" + b"\x00\x01\x02\x03"],
                                               plte=b"\xFF\x00\x00\x00\xFF\x00\x00\x00\xFF",
                                               trns=b"\x00" * 6), E_FORMAT))
    # 20. tRNS on an RGBA image (invalid per spec)
    quad = refs[1][1]
    i_at, ln = find_chunk(quad, b"IDAT")
    trns_chunk = chunk(b"tRNS", b"\x00\x00")
    rejects.append(("TRNS_ON_RGBA", quad[:i_at] + trns_chunk + quad[i_at:], E_FORMAT))
    # 21. tRNS after IDAT (ordering violation)
    ptrns = refs[7][1]  # PAL_TRNS has tRNS before IDAT
    i_at, ln = find_chunk(ptrns, b"tRNS")
    i_end, _ = find_chunk(ptrns, b"IDAT")
    trns_c = ptrns[i_at:i_at + 12 + ln]
    rest = ptrns[:i_at] + ptrns[i_at + 12 + ln:]
    i_at2, ln2 = find_chunk(rest, b"IDAT")
    rejects.append(("TRNS_AFTER_IDAT", rest[:i_at2 + 12 + ln2] + trns_c + rest[i_at2 + 12 + ln2:], E_CHUNK))
    # 22. duplicate PLTE (hand-built explicitly)
    dup_plte_png = (b"\x89PNG\r\n\x1a\n"
                    + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 1, 8, 3, 0, 0, 0))
                    + chunk(b"PLTE", b"\xFF\x00\x00")
                    + chunk(b"PLTE", b"\x00\xFF\x00")
                    + chunk(b"IDAT", zlib.compress(b"\x00\x00"))
                    + chunk(b"IEND", b""))
    rejects.append(("DUP_PLTE", dup_plte_png, E_CHUNK))
    # 23. data after IEND
    rejects.append(("DATA_AFTER_IEND", grad + b"\x00\x00\x00\x00IEND\xaeB`\x82", E_CHUNK))
    # 24. IEND with nonzero length
    rejects.append(("IEND_NONZERO", grad[:-12] + chunk(b"IEND", b"\x00"), E_CHUNK))
    # 25. empty IDAT (zero-length image data)
    empty_idat_png = (b"\x89PNG\r\n\x1a\n"
                      + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 2, 8, 2, 0, 0, 0))
                      + chunk(b"IDAT", b"")
                      + chunk(b"IEND", b""))
    rejects.append(("EMPTY_IDAT", empty_idat_png, E_TRUNC))
    # 26. corrupt adler trailer WITH repaired chunk CRC (reaches the adler gate)
    i_at, ln = find_chunk(grad, b"IDAT")  # re-resolve: case 20 rebound these for quad
    b = bytearray(grad)
    b[i_at + 8 + ln - 1] ^= 0x01
    crc = zlib.crc32(bytes(b[i_at + 4:i_at + 8 + ln])) & 0xFFFFFFFF
    b[i_at + 8 + ln:i_at + 12 + ln] = struct.pack(">I", crc)
    rejects.append(("BAD_ADLER_REPAIRED_CRC", bytes(b), E_INFLATE))
    # 27. invalid zlib header (both wrapper bytes garbage)
    b = bytearray(grad)
    b[i_at + 8] = 0xFF
    b[i_at + 9] = 0xFF
    crc = zlib.crc32(bytes(b[i_at + 4:i_at + 8 + ln])) & 0xFFFFFFFF
    b[i_at + 8 + ln:i_at + 12 + ln] = struct.pack(">I", crc)
    rejects.append(("BAD_ZLIB_HEADER", bytes(b), E_INFLATE))
    # 28. size mismatch: IHDR claims 4 rows, scanlines provide 2
    rows2 = [b"\x00" + b"\x00\xFF\x00" * 4] * 2
    rejects.append(("SIZE_MISMATCH", build_png(4, 4, 2, 8, rows2), E_SIZE))
    # 29. oversized dimensions (w*h beyond the documented cap)
    rejects.append(("TOOLARGE", build_png(8192, 8192, 2, 8, [b"\x00" + b"\x00" * 12]), E_TOOLARGE))
    # 30. unknown CRITICAL chunk (uppercase first byte, unrecognized)
    unk = chunk(b"ZZZZ", b"\x00")
    rejects.append(("UNKNOWN_CRITICAL", b"\x89PNG\r\n\x1a\n"
                    + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 2, 8, 2, 0, 0, 0))
                    + unk
                    + chunk(b"IDAT", zlib.compress(b"\x00" + b"\x00\xFF\x00" * 4))
                    + chunk(b"IEND", b""), E_CHUNK))

    # =====================================================================
    # Emit
    # =====================================================================
    with open(OUT, "w") as f:
        f.write("// --------------------------------------------------------------------\n")
        f.write("// GENERATED FILE - DO NOT EDIT BY HAND.\n")
        f.write("// Regenerate (repo root):  python3 scripts/gen-test-png.py\n")
        f.write("//\n")
        f.write("// Oracle constants for runtime/png_decode_tests.blood (Arc A texture\n")
        f.write("// pipeline - PNG decode). Reference PNGs are Pillow-generated; ground\n")
        f.write("// truth is Pillow convert(\"RGBA\") for library-saved images and an\n")
        f.write("// INDEPENDENT Python scanline-filter reconstruction for hand-built\n")
        f.write("// ones. Rejection cases carry their exact expected PNG_E_* code.\n")
        f.write("// --------------------------------------------------------------------\n")
        f.write("\nnamespace niubee.runtime\n\n")
        for name, png, w, h, rgba in refs:
            emit_bytes(f, f"PNGT_{name}_PNG", png)
            emit_bytes(f, f"PNGT_{name}_RGBA", rgba)
            f.write(f"pub const PNGT_{name}_W: u64 = {w}u64\n")
            f.write(f"pub const PNGT_{name}_H: u64 = {h}u64\n\n")
        f.write("// ---- rejection battery ----\n")
        f.write(f"pub const PNGR_N: u64 = {len(rejects)}u64\n\n")
        for i, (name, data, code) in enumerate(rejects):
            f.write(f"// case {i}: {name} -> code {code}\n")
            f.write(f'pub const PNGR{i}_NAME: str = "{name}"\n')
            f.write(f"pub const PNGR{i}_CODE: u64 = {code}u64\n")
            emit_bytes(f, f"PNGR{i}_BYTES", data)

    print(f"wrote {OUT} ({os.path.getsize(OUT)} bytes)")
    print(f"  refs: {len(refs)}  rejects: {len(rejects)}")
    for name, png, w, h, rgba in refs:
        print(f"    {name}: {w}x{h} png={len(png)}B")
    for name, _, code in rejects:
        print(f"    RJ {name} -> {code}")


if __name__ == "__main__":
    main()
