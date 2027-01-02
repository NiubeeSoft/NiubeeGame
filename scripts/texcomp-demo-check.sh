#!/bin/sh
# Headless-contract check for the GPU texture compression arc 3 wave W3
# integration demo (r223 design spec section 6.4 / section 7 W3): builds the
# demo (texcomp.demo.main), regenerates its KTX2 fixtures, runs the GPU leg
# through scripts/with-wgpu.sh, and requires the in-binary [tc] witness lines
# PLUS shell-side arithmetic re-derivation of the claims that do not depend
# on the binary's own bools:
#
#   - the feature mask's family bits (pure arithmetic: bit extraction via
#     div/mod - POSIX sh has no bitwise operators);
#   - the per-format SIZE RATIOS re-derived from the printed level sizes
#     (ETC2 8:1, BC7 4:1, ASTC4x4 4:1, ASTC8x8 16:1 - exact division with a
#     zero-remainder check) AND cross-checked against the fixtures' ON-DISK
#     sizes (independent of the demo's Fs.read);
#   - the ZSTD FILE-LEVEL ratio (RGBA8-equivalent / on-disk file size) with a
#     structural floor + the measured value printed (the exact ratio drifts
#     with the libzstd version - the gen-test-ktx2.py discipline: consumers
#     assert content/floors, never frame-byte-exact sizes);
#   - the CPU-lane verdict CODE (100, re-asserted outside the KTX2_E_* parse
#     error table 0..7 - the report-namespace separation) and its negative
#     control (0);
#   - the identity witness's framediff (re-extracted and compared to 0 -
#     element-wise, NO folded hash) and the consumption framediff (> 0);
#   - the quadrant pixel probes against the PROBE-VERIFIED decode values
#     (tc_w3etc/tc_w3etc2, throwaway /tmp probes, run against this dylib):
#     red/green/blue/yellow at FULL 8-bit precision, alpha 255;
#   - the full diff-localizer battery (ETC2 asserted rows+cols incl.
#     orientation; BC7 placement-only labels per O-W3-c; ASTC render GATED
#     per O-W3-b with the printed reason).
#
# The GPU leg runs the demo TWICE and diffs the outputs (render determinism
# across process runs - every witness value must be stable).
#
# HONEST GAP (the W2 pattern carries over): this GPU leg is LOCAL-MACOS ONLY
# - it needs a real GPU device (this machine's Metal stack reports feature
# mask 0x7: BC+ETC2+ASTC). CI has NO macOS runner, so this script is NEVER
# claimed as CI; CI carries the headless W1 parser suite (runtime/
# ktx2_decode_tests.blood) + the wgpu-free texcomp_common harness instead.
# Per-family sampling health gating (pinned by W2.1, SEPARATE from placement):
# ETC2 healthy (asserted here); BC7 placement correct but sampling color
# fidelity UNRESOLVED (O-W3-c - placement-only labels); ASTC sampling broken
# independent of placement (O-W3-b - render witnesses gated entirely).
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

echo "generating texcomp-demo fixtures ..."
python3 scripts/gen-texcomp-demo-ktx2.py > "$WORK/gen.out" 2>&1 || {
    cat "$WORK/gen.out"
    fail "fixture generation (scripts/gen-texcomp-demo-ktx2.py)"
}

echo "building texcomp.demo ..."
blood build texcomp.demo.main --dev -o "$WORK/texcomp-demo" || fail "build texcomp.demo.main"

echo "running GPU leg (run 1 of 2 - LOCAL-MACOS ONLY, see the header note) ..."
sh scripts/with-wgpu.sh "$WORK/texcomp-demo" > "$WORK/gpu1.out" 2>&1 || {
    cat "$WORK/gpu1.out"
    fail "texcomp-demo GPU leg exited non-zero (run 1)"
}
echo "running GPU leg (run 2 of 2 - determinism) ..."
sh scripts/with-wgpu.sh "$WORK/texcomp-demo" > "$WORK/gpu2.out" 2>&1 || {
    cat "$WORK/gpu2.out"
    fail "texcomp-demo GPU leg exited non-zero (run 2)"
}
# Render determinism across process runs: every [tc] line must be stable.
if ! diff "$WORK/gpu1.out" "$WORK/gpu2.out" > "$WORK/det.diff" 2>&1; then
    cat "$WORK/det.diff"
    fail "GPU leg outputs differ across runs (determinism)"
fi
cat "$WORK/gpu1.out"
OUT="$WORK/gpu1.out"

# ---- umbrella + init/gate ----
grep -q "\[tc\] checks green" "$OUT" || fail "checks green"
grep -q "\[tc\] init=ok mask=" "$OUT" || fail "init/mask line"
MASK=$(sed -nE 's/^\[tc\] init=ok mask=(-?[0-9]+).*$/\1/p' "$OUT")
[ -n "$MASK" ] || fail "mask value extraction"
# Feature mask non-zero + the ETC2 bit (bit1) set - pure div/mod arithmetic.
[ "$MASK" -ne 0 ] || fail "feature mask is zero (no compression families)"
ETC2_BIT=$(( (MASK / 2) % 2 ))
BC_BIT=$(( MASK % 2 ))
ASTC_BIT=$(( (MASK / 4) % 2 ))
[ "$ETC2_BIT" = "1" ] || fail "ETC2 family bit absent from mask $MASK (asserted witnesses need it)"
grep -q "\[tc\] gate-etc2=true" "$OUT" || fail "gate-etc2 witness"
# Per-family gating: the demo prints `gated reason=...` when the bit is
# present, `absent` when not - both are honest outcomes; assert the matching
# one (this machine: all three bits present -> both gated lines required).
if [ "$ASTC_BIT" = "1" ]; then
    grep -q "\[tc\] gate-astc=gated reason=O-W3-b" "$OUT" || fail "gate-astc gated witness (O-W3-b)"
else
    grep -q "\[tc\] gate-astc=absent" "$OUT" || fail "gate-astc absent witness"
fi
if [ "$BC_BIT" = "1" ]; then
    grep -q "\[tc\] gate-bc7=gated reason=O-W3-c" "$OUT" || fail "gate-bc7 gated witness (O-W3-c)"
else
    grep -q "\[tc\] gate-bc7=absent" "$OUT" || fail "gate-bc7 absent witness"
fi

# ---- file reads (six fixtures) + on-disk size cross-check ----
for f in etc2_identity etc2_zstd_ratio etc2_chain bc7_synth astc4_synth astc8_synth; do
    grep -q "\[tc\] file-read name=${f}.ktx2 bytes=[0-9]\+ ok=true" "$OUT" || fail "file-read ${f}.ktx2"
done
# Independent size derivation: the demo's Fs.read counts must equal the
# fixtures' on-disk sizes (regenerated above - deterministic generator).
for f in etc2_identity etc2_zstd_ratio etc2_chain bc7_synth astc4_synth astc8_synth; do
    NB_DEMO=$(sed -nE "s|^\[tc\] file-read name=${f}\.ktx2 bytes=([0-9]+) ok=true.*$|\1|p" "$OUT")
    [ -n "$NB_DEMO" ] || fail "byte-count extraction ${f}.ktx2"
    NB_DISK=$(wc -c < "experiments/texcomp-demo/assets/${f}.ktx2" | tr -d ' ')
    [ "$NB_DEMO" = "$NB_DISK" ] || fail "${f}.ktx2 demo bytes $NB_DEMO != on-disk $NB_DISK"
done

# ---- asset seams (element-wise identity claims) ----
grep -q "\[tc\] seam-bundle=true entries=6" "$OUT" || fail "seam-bundle"
grep -q "\[tc\] seam-res=true handle=[0-9]\+ kind=0 bytes=[0-9]\+" "$OUT" || fail "seam-res"
# Cross-check: the resource-registry readback count equals the identity
# fixture's byte count (independent derivation).
NB_ID=$(sed -nE 's|^\[tc\] file-read name=etc2_identity\.ktx2 bytes=([0-9]+) ok=true.*$|\1|p' "$OUT")
NB_RES=$(sed -nE 's|^\[tc\] seam-res=true handle=[0-9]+ kind=0 bytes=([0-9]+).*$|\1|p' "$OUT")
[ "$NB_ID" = "$NB_RES" ] || fail "seam-res bytes $NB_RES != file-read bytes $NB_ID"

# ---- D5 CPU-lane refusal (verdict code re-derivation) ----
grep -q "\[tc\] cpu-verdict=100" "$OUT" || fail "cpu-verdict (want KTX2_CPU_LANE_SKIPPED=100)"
VD=$(sed -nE 's/^\[tc\] cpu-verdict=([0-9]+).*$/\1/p' "$OUT")
[ "$VD" = "100" ] || fail "cpu-verdict value $VD != 100"
# The verdict code must sit OUTSIDE the KTX2_E_* parse-error table (0..7) -
# the report-namespace separation (a policy verdict, not a parse error).
[ "$VD" -gt 7 ] || fail "cpu-verdict $VD collides with the KTX2_E_* table (0..7)"
grep -q "\[tc\] cpu-verdict-negative=0" "$OUT" || fail "cpu-verdict-negative (want 0)"

# ---- W1 parse of the seam-retrieved identity bytes ----
grep -q "\[tc\] parse=true vk=149 dims=16x16 levels=1 scheme=2 bw=4 bh=4 bpb=8" "$OUT" || fail "identity parse shape"

# ---- upload + sampler + identity + consumption ----
grep -q "\[tc\] upload=0" "$OUT" || fail "compressed slot upload rc"
grep -q "\[tc\] sampler=0" "$OUT" || fail "slot sampler rc"
# Quadrant pixel probes vs the PROBE-VERIFIED decode values (full 8-bit).
grep -q "\[tc\] id-px tl=(255,0,0,255) tr=(0,255,0,255) bl=(0,0,255,255) br=(255,255,0,255)" "$OUT" || fail "id-px quadrant probes"
grep -q "\[tc\] identity=true framediff=0" "$OUT" || fail "identity witness"
FD=$(sed -nE 's/^\[tc\] identity=(true|false) framediff=([0-9]+).*$/\2/p' "$OUT")
[ "$FD" = "0" ] || fail "identity framediff $FD != 0 (element-wise)"
grep -q "\[tc\] consumed=true framediff=" "$OUT" || fail "consumption witness"
FDC=$(sed -nE 's/^\[tc\] consumed=(true|false) framediff=([0-9]+).*$/\2/p' "$OUT")
[ -n "$FDC" ] || fail "consumption framediff extraction"
[ "$FDC" -gt 0 ] || fail "consumption framediff $FDC !> 0 (slot texture not consumed?)"

# ---- diff-localizer battery (ETC2 asserted; BC7 placement-only) ----
for r in 0 1 2 3; do
    grep -q "\[tc\] loc-row${r}=true inband=true" "$OUT" || fail "ETC2 diff-localizer row$r"
    grep -q "\[tc\] bc7-loc-row${r}=true inband=true placement-only" "$OUT" || fail "BC7 placement-only row$r"
done
for c in 0 1 2 3; do
    grep -q "\[tc\] loc-col${c}=true inband=true orientation" "$OUT" || fail "ETC2 diff-localizer col$c (orientation)"
    grep -q "\[tc\] bc7-loc-col${c}=true inband=true placement-only orientation" "$OUT" || fail "BC7 placement-only col$c (orientation)"
done

# ---- multi-level chain upload (rebased level offsets) ----
grep -q "\[tc\] chain-upload=0 levels=3" "$OUT" || fail "chain upload"

# ---- gated-family + ZSTD-ratio parses ----
grep -q "\[tc\] bc7-parse=true vk=145 dims=16x16 levels=1 scheme=0" "$OUT" || fail "bc7 parse"
grep -q "\[tc\] astc4-parse=true vk=157 dims=16x16 levels=1 scheme=0" "$OUT" || fail "astc4 parse"
grep -q "\[tc\] astc8-parse=true vk=171 dims=16x16 levels=1 scheme=0" "$OUT" || fail "astc8 parse"
grep -q "\[tc\] zstd-ratio-parse=true vk=149 dims=40x40 levels=1 scheme=2" "$OUT" || fail "zstd-ratio parse"

# ---- size-ratio arithmetic re-derivation (the load-bearing numbers) ----
# Per-format level-data ratios: exact division + zero remainder.
check_ratio() {
    # $1 = tag, $2 = expected ratio
    TAG=$1
    EXPECT=$2
    LINE=$(sed -nE "s|^\[tc\] size-$1 rgba=([0-9]+) comp=([0-9]+).*\$|\1 \2|p" "$OUT")
    [ -n "$LINE" ] || fail "size-$TAG line"
    set -- $LINE
    RGBA=$1
    COMP=$2
    [ "$COMP" -gt 0 ] || fail "size-$TAG comp size zero"
    [ $(( RGBA % COMP )) = "0" ] || fail "size-$TAG ratio not integral ($RGBA/$COMP)"
    [ $(( RGBA / COMP )) = "$EXPECT" ] || fail "size-$TAG ratio $(( RGBA / COMP )) != expected $EXPECT"
}
check_ratio etc2 8     # ETC2 RGB8A1: 8 bytes/block vs 64 B/texel-area -> 8:1
check_ratio bc7 4      # BC7: 16 B/block -> 4:1
check_ratio astc4 4    # ASTC 4x4: 16 B/block -> 4:1
check_ratio astc8 16   # ASTC 8x8: 16 B per 64-texel block -> 16:1

# ZSTD file-level ratio: RGBA8-equivalent / on-disk file size. The exact
# ratio drifts with the libzstd version (frame overhead dominates small flat
# payloads), so: structural floor (>= 8:1) + the measured value printed. The
# 38-49:1 regime is what libzstd 1.6.0 on this machine produces for the
# 40x40 flat fixture (measured at generation time).
ZLINE=$(sed -nE 's|^\[tc\] size-zstd-file rgba=([0-9]+) file=([0-9]+).*$|\1 \2|p' "$OUT")
[ -n "$ZLINE" ] || fail "size-zstd-file line"
set -- $ZLINE
ZRGBA=$1
ZFILE=$2
[ "$ZFILE" -gt 0 ] || fail "zstd file size zero"
ZDISK=$(wc -c < experiments/texcomp-demo/assets/etc2_zstd_ratio.ktx2 | tr -d ' ')
[ "$ZFILE" = "$ZDISK" ] || fail "zstd file bytes $ZFILE != on-disk $ZDISK"
ZRATIO=$(( ZRGBA / ZFILE ))
[ "$ZRATIO" -ge 8 ] || fail "zstd file-level ratio $ZRATIO below the structural floor 8"
echo "[check] zstd file-level ratio = ${ZRGBA}/${ZFILE} = ~${ZRATIO}:1 (libzstd-version-dependent; 38-49:1 observed on libzstd 1.6.0)"

echo "texcomp-demo check: ALL GREEN (GPU leg LOCAL-MACOS ONLY - not a CI claim)"