#!/usr/bin/env python3
"""CUBICSPLINE INTEROP verification generator (Arc A deepening part 6).

This generator closes the part-5 flagged top-risk item: the CUBICSPLINE
convention (tangent interleave order + duration scaling) had been sourced
from the task arc brief's spec-table restatement and was NEVER verified
against an independent source. Two verification routes landed together:

ROUTE A (normative text): the glTF 2.0 specification v2.0.1 (registry.khronos.
org/glTF/specs/2.0/glTF-2.0.html, fetched verbatim) defines the convention
NORMATIVEly in two places:
  - Section 5.8.2 (animation.sampler.interpolation): "CUBICSPLINE ... The
    number of output elements MUST equal three times the number of input
    elements. For each input element, the output stores three elements, an
    in-tangent, a spline vertex, and an out-tangent. There MUST be at least
    two keyframes when using this interpolation."
    -> storage order [inTangent, value, outTangent] PER KEY (the interleave
       question), the 3x count rule, and the >=2-keyframe requirement.
  - Appendix C.5 (Cubic Spline Interpolation; normative - not marked
    informative): with a_k = in-tangent, b_k = out-tangent, t_d = segment
    duration, t = normalized factor:
      v_t = (2t^3 - 3t^2 + 1)*v_k + t_d*(t^3 - 2t^2 + t)*b_k
            + (-2t^3 + 3t^2)*v_{k+1} + t_d*(t^3 - t^2)*a_{k+1}
    -> the endpoint tangents ARE duration-scaled (t_d factors), the Hermite
       basis is exactly the one gt_hermite_comp pins, and tangents are in
       VALUE-per-TIME units (the t_d conversion to u-space derivatives).
    Also: interpolated rotation quaternions MUST be normalized (C.5); the
    first in-tangent a_1 and last out-tangent b_n SHOULD be zeros as unused
    (C.5); an exact timestamp hit uses the stored value as-is (C.1).
  VERDICT: the Blood implementation MATCHES the spec convention term-for-
  term (interleave order, duration scaling, basis polynomials, 3x count,
  rotation normalization, endpoint-tangent-unused convention, exact-hit
  as-is rule). One LENIENCY gap surfaced: the spec's >=2-keyframe MUST was
  not enforced (single-key cubics imported); part 6 added the gate.

ROUTE B (independent reference diff): this generator builds an asset whose
CUBICSPLINE channel is DERIVED FROM KNOWN ANALYTIC POLYNOMIALS (x = t^2,
y = t^3, z = 5 constant over non-uniform segments [0,1,3,4]), so any
correct evaluator reproduces the polynomials EXACTLY (cubic Hermite
interpolation reproduces cubics). The expected samples come from an
INDEPENDENT f64 implementation of the spec C.5 formula written from the
spec text (different expression tree than the Blood code: power operator
vs repeated multiplication, coefficient-first accumulation) - NOT a mirror
of the Blood expression tree. The unit-test block pins the Blood sampling
output element-wise against these reference values:
  - clamped ends + exact key hits: BIT-EXACT (convention-independent);
  - interior dyadic grid (1/16 steps): BIT-EXACT expected (all intermediates
    dyadic within f32 precision - verified here: f32(spec-ref) ==
    f32(analytic) at every interior grid point);
  - non-dyadic probes: tight absolute tolerance (f32 rounding allowance).

DISCRIMINATION (teeth, computed below): the wrong conventions deviate from
the analytic ground truth by O(1) at the pinned interior times - dropping
the duration scaling, swapping the in/out tangent slots, or reading the
value slot from the wrong offset all fire the element-wise pins loudly.

Regenerate (repo root):
  <bundled python> experiments/gltf-demo/gen-cubic-interop.py --emit-unit PATH
(no demo asset: the verification lives entirely in the unit-test block.)
"""
import json
import struct
import sys

MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A  # 'JSON'
CHUNK_BIN = 0x004E4942   # 'BIN\0'


# --------------------------------------------------------------------------
# f32 helpers (lit_f32 pattern: exact bit round-trip).
# --------------------------------------------------------------------------

def f32_of(x):
    return struct.unpack("<f", struct.pack("<f", float(x)))[0]


def lit_f32(x):
    return repr(f32_of(x)) + "f32"


# --------------------------------------------------------------------------
# The channel design: known analytic polynomials over NON-UNIFORM segments.
# Times [0, 1, 3, 4] give durations 1, 2, 1 - a missing duration-scaling
# factor changes every interior sample on the dt=2 segment, and the
# asymmetric per-segment tangents catch interleave-order swaps.
# --------------------------------------------------------------------------

TIMES = [0.0, 1.0, 3.0, 4.0]


def px(t):
    return t * t


def py(t):
    return t ** 3


def pz(t):
    return 5.0


def dpx(t):
    return 2.0 * t


def dpy(t):
    return 3.0 * t * t


# Per key: [inTangent(3), value(3), outTangent(3)] - the spec 5.8.2 layout.
# Tangents are VALUE-per-TIME (spec C.5 scales them by t_d). Key 0's in-
# tangent and key 3's out-tangent are unused (zeros; spec C.5 SHOULD-zero).
OUT_KEYS = [
    [(0.0, 0.0, 0.0), (px(0.0), py(0.0), pz(0.0)), (dpx(0.0), dpy(0.0), 0.0)],
    [(dpx(1.0), dpy(1.0), 0.0), (px(1.0), py(1.0), pz(1.0)), (dpx(1.0), dpy(1.0), 0.0)],
    [(dpx(3.0), dpy(3.0), 0.0), (px(3.0), py(3.0), pz(3.0)), (dpx(3.0), dpy(3.0), 0.0)],
    [(dpx(4.0), dpy(4.0), 0.0), (px(4.0), py(4.0), pz(4.0)), (0.0, 0.0, 0.0)],
]
VALS = [c for k in OUT_KEYS for slot in k for c in slot]
assert len(VALS) == 36  # 4 keys x 3 slots x 3 components

# Probe times by class.
CLAMP_T = [-1.0, -0.25, 4.25, 9.0]          # outside the key range (clamped ends)
KEYHIT_T = [0.0, 1.0, 3.0, 4.0]             # exact key hits (C.1 as-is rule)
DYAD_T = [i / 16.0 for i in range(1, 64)]   # interior 1/16 grid (0 < t < 4)
NDYAD_T = [0.37, 1.7, 2.9, 3.99]            # non-dyadic (tolerance band)
ALL_T = CLAMP_T + KEYHIT_T + DYAD_T + NDYAD_T


# --------------------------------------------------------------------------
# INDEPENDENT reference: the spec Appendix C.5 formula in f64, written from
# the spec text (power operator, coefficient-first form). This is NOT a
# mirror of the Blood expression tree - it shares only the spec.
# --------------------------------------------------------------------------

def spec_ref(t):
    """Spec C.5 evaluation with the engine's documented clamp policy at the
    ends (the spec defines t_c strictly between keys; end behavior is
    implementation policy - clamping is what the Blood sampler documents and
    what the format's lack of a loop concept implies)."""
    n = len(TIMES)
    if t <= TIMES[0]:
        return tuple(OUT_KEYS[0][1])
    if t >= TIMES[-1]:
        return tuple(OUT_KEYS[-1][1])
    k = 0
    while k + 1 < n and TIMES[k + 1] <= t:
        k += 1
    tk, tk1 = TIMES[k], TIMES[k + 1]
    td = tk1 - tk
    u = (t - tk) / td
    if t == tk:
        return tuple(OUT_KEYS[k][1])  # C.1: exact hit uses the value as-is
    vk = OUT_KEYS[k][1]
    bk = OUT_KEYS[k][2]
    vk1 = OUT_KEYS[k + 1][1]
    ak1 = OUT_KEYS[k + 1][0]
    h00 = 2 * u ** 3 - 3 * u ** 2 + 1
    h10 = u ** 3 - 2 * u ** 2 + u
    h01 = -2 * u ** 3 + 3 * u ** 2
    h11 = u ** 3 - u ** 2
    return tuple(h00 * vk[c] + td * h10 * bk[c] + h01 * vk1[c] + td * h11 * ak1[c]
                 for c in range(3))


def analytic(t):
    """Ground truth: the generating polynomials."""
    return (px(t), py(t), pz(t))


def wrong_no_dt_scale(t):
    """Mutation model: forget the t_d factors (tangents used raw)."""
    n = len(TIMES)
    if t <= TIMES[0]:
        return tuple(OUT_KEYS[0][1])
    if t >= TIMES[-1]:
        return tuple(OUT_KEYS[-1][1])
    k = 0
    while k + 1 < n and TIMES[k + 1] <= t:
        k += 1
    tk, tk1 = TIMES[k], TIMES[k + 1]
    u = (t - tk) / (tk1 - tk)
    if t == tk:
        return tuple(OUT_KEYS[k][1])
    vk = OUT_KEYS[k][1]
    bk = OUT_KEYS[k][2]
    vk1 = OUT_KEYS[k + 1][1]
    ak1 = OUT_KEYS[k + 1][0]
    h00 = 2 * u ** 3 - 3 * u ** 2 + 1
    h10 = u ** 3 - 2 * u ** 2 + u
    h01 = -2 * u ** 3 + 3 * u ** 2
    h11 = u ** 3 - u ** 2
    return tuple(h00 * vk[c] + h10 * bk[c] + h01 * vk1[c] + h11 * ak1[c]
                 for c in range(3))


def wrong_swap_slots(t):
    """Mutation model: read slot 0 as out-tangent and slot 2 as in-tangent
    (the interleave-order swap)."""
    n = len(TIMES)
    if t <= TIMES[0]:
        return tuple(OUT_KEYS[0][1])
    if t >= TIMES[-1]:
        return tuple(OUT_KEYS[-1][1])
    k = 0
    while k + 1 < n and TIMES[k + 1] <= t:
        k += 1
    tk, tk1 = TIMES[k], TIMES[k + 1]
    td = tk1 - tk
    u = (t - tk) / td
    if t == tk:
        return tuple(OUT_KEYS[k][1])
    vk = OUT_KEYS[k][1]
    bk = OUT_KEYS[k][0]   # SWAPPED: slot 0 (really the in-tangent)
    vk1 = OUT_KEYS[k + 1][1]
    ak1 = OUT_KEYS[k + 1][2]  # SWAPPED: slot 2 (really the out-tangent)
    h00 = 2 * u ** 3 - 3 * u ** 2 + 1
    h10 = u ** 3 - 2 * u ** 2 + u
    h01 = -2 * u ** 3 + 3 * u ** 2
    h11 = u ** 3 - u ** 2
    return tuple(h00 * vk[c] + td * h10 * bk[c] + h01 * vk1[c] + td * h11 * ak1[c]
                 for c in range(3))


# --------------------------------------------------------------------------
# Self-checks: the reference reproduces the analytic polynomials; the wrong
# conventions deviate loudly (the discrimination record).
# --------------------------------------------------------------------------

def self_check():
    worst_ref = 0.0
    for t in ALL_T:
        r = spec_ref(t)
        a = analytic(t)
        if t <= TIMES[0] or t >= TIMES[-1] or t in KEYHIT_T:
            continue  # clamp/key-hit classes pin the stored values directly
        worst_ref = max(worst_ref, max(abs(r[c] - a[c]) for c in range(3)))
    assert worst_ref < 1e-9, worst_ref
    # f32-level agreement on the interior dyadic grid (the bit-exact pin
    # premise): f32(spec-ref) == f32(analytic) everywhere.
    for t in DYAD_T:
        r = spec_ref(t)
        a = analytic(t)
        for c in range(3):
            assert struct.pack("<f", f32_of(r[c])) == struct.pack("<f", f32_of(a[c])), (t, c)
    # Discrimination: the wrong conventions must deviate from the analytic
    # truth by O(1) somewhere on the pinned grid (else the test has no teeth).
    worst_nodesc = 0.0
    worst_swap = 0.0
    for t in DYAD_T + NDYAD_T:
        a = analytic(t)
        worst_nodesc = max(worst_nodesc, max(abs(wrong_no_dt_scale(t)[c] - a[c]) for c in range(3)))
        worst_swap = max(worst_swap, max(abs(wrong_swap_slots(t)[c] - a[c]) for c in range(3)))
    assert worst_nodesc > 0.1, worst_nodesc
    assert worst_swap > 0.1, worst_swap
    print("self-check OK: ref-vs-analytic worst %.3e; no-dt-scale deviation %.4f; slot-swap deviation %.4f"
          % (worst_ref, worst_nodesc, worst_swap))
    return worst_nodesc, worst_swap


# --------------------------------------------------------------------------
# GLB assembly (node-only scene; the animation carries the verification).
# --------------------------------------------------------------------------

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


def build_glb():
    tim_c = b"".join(struct.pack("<f", float(t)) for t in TIMES)
    val_c = b"".join(struct.pack("<f", float(v)) for v in VALS)
    chunks = [tim_c, val_c]
    jobj = {
        "asset": {"version": "2.0", "generator": "niubee-gen-cubic-interop"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "InteropRoot"}],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": len(TIMES), "type": "SCALAR"},
            {"bufferView": 1, "componentType": 5126, "count": len(VALS) // 3, "type": "VEC3"},
        ],
        "animations": [{
            "name": "polyRepro",
            "samplers": [{"input": 0, "output": 1, "interpolation": "CUBICSPLINE"}],
            "channels": [{"sampler": 0, "target": {"node": 0, "path": "translation"}}],
        }],
        "buffers": [{"byteLength": sum(len(c) for c in chunks)}],
        "bufferViews": [{"buffer": 0, "byteOffset": sum(len(c) for c in chunks[:i]),
                         "byteLength": len(c)} for i, c in enumerate(chunks)],
    }
    return glb_pack(jobj, b"".join(chunks))


# --------------------------------------------------------------------------
# Blood emission helpers (same patterns as the sibling generators).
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


def main():
    emit_unit = None
    if "--emit-unit" in sys.argv:
        emit_unit = sys.argv[sys.argv.index("--emit-unit") + 1]

    self_check()
    glb = build_glb()

    ut = []
    ut.append("// ===========================================================================")
    ut.append("// GENERATED BLOCK - DO NOT EDIT BY HAND.")
    # R125 lesson: runtime/ files must never contain the experiments path
    # substring - name the generator by package, not full path.
    ut.append("// Produced by the gltf.demo package's gen-cubic-interop.py generator")
    ut.append("// (CUBICSPLINE interop verification, part 6). Regenerate: run the")
    ut.append("// generator with --emit-unit and diff this block against the fresh")
    ut.append("// output (deterministic: identical bytes).")
    ut.append("// ===========================================================================")
    ut.append("")
    ut.append("// The CUI asset: a node-only scene whose single CUBICSPLINE translation")
    ut.append("// channel is DERIVED FROM KNOWN ANALYTIC POLYNOMIALS (x = t^2, y = t^3,")
    ut.append("// z = 5) over the NON-UNIFORM segments [0, 1, 3, 4]. Cubic Hermite")
    ut.append("// interpolation reproduces cubics exactly, so a correct evaluator lands")
    ut.append("// on the polynomials; the expected values below come from an INDEPENDENT")
    ut.append("// f64 implementation of the spec Appendix C.5 formula (not a mirror of")
    ut.append("// the Blood expression tree). See the generator docstring for the full")
    ut.append("// convention verdict (spec 5.8.2 + Appendix C.5, fetched verbatim).")
    ut.append("")
    ut.append(emit_bytes("CUI_GLB", glb))
    ut.append("")
    ut.append("// Clamp-region probe times (outside the key range: the engine's documented")
    ut.append("// end-clamping holds the first/last key value - convention-independent).")
    ut.append(emit_f32("CUI_CLAMP_T", [f32_of(t) for t in CLAMP_T]))
    ut.append("")
    ut.append("// Expected clamp values: the first key's value at the low end, the last")
    ut.append("// key's value at the high end (flat: every probe shares the pair).")
    ut.append(emit_f32("CUI_CLAMP_LO_V", [f32_of(c) for c in OUT_KEYS[0][1]]))
    ut.append("")
    ut.append(emit_f32("CUI_CLAMP_HI_V", [f32_of(c) for c in OUT_KEYS[-1][1]]))
    ut.append("")
    ut.append("// Exact key-hit times (spec C.1: the stored value is used as-is; the")
    ut.append("// sampler's u == 0 fast path returns it BIT-EXACTLY).")
    ut.append(emit_f32("CUI_KEYHIT_T", [f32_of(t) for t in KEYHIT_T]))
    ut.append("")
    kh_v = []
    for k in KEYHIT_T:
        kh_v.extend(f32_of(c) for c in OUT_KEYS[TIMES.index(k)][1])
    ut.append(emit_f32("CUI_KEYHIT_V", kh_v))
    ut.append("")
    ut.append("// Interior dyadic grid (1/16 steps, 0 < t < 4): f32-exact expected")
    ut.append("// (verified at generation time: f32(spec-ref) == f32(analytic) at")
    ut.append("// every grid point - all intermediates dyadic within f32 precision).")
    ut.append(emit_f32("CUI_DYAD_T", [f32_of(t) for t in DYAD_T]))
    ut.append("")
    dy_v = []
    for t in DYAD_T:
        r = spec_ref(t)
        dy_v.extend(f32_of(c) for c in r)
    ut.append(emit_f32("CUI_DYAD_V", dy_v))
    ut.append("")
    ut.append("// Non-dyadic probes: tolerance-band expected values (f32 rounding")
    ut.append("// allowance; the test asserts a tight absolute band - any convention")
    ut.append("// error deviates by O(1), orders of magnitude above the band).")
    ut.append(emit_f32("CUI_NDYAD_T", [f32_of(t) for t in NDYAD_T]))
    ut.append("")
    nd_v = []
    for t in NDYAD_T:
        r = spec_ref(t)
        nd_v.extend(f32_of(c) for c in r)
    ut.append(emit_f32("CUI_NDYAD_V", nd_v))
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