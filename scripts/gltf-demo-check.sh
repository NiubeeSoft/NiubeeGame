#!/bin/sh
# Headless contract check for the glTF import demo (Arc A): builds twice
# (native + wasip1 dual, skin/nav/rb-demo precedent) and requires the
# in-binary assertions - import shape (4 nodes / 3 mesh records / 2
# materials from the embedded GLB), apex-vertex world-position witness,
# apex-ink + mirror-clear orientation pixels, bright/dark normal-direction
# shading pair, red/green UV-routed atlas regions, ink presence, double-import
# element-wise determinism, double-render BMP byte determinism - PLUS the
# cross-leg byte-identity contract: both legs emit the raw BMP bytes as a hex
# line ([gd] hex=...) and this script compares those payloads literally -
# byte identity across targets with no hash fold in the equality claim. The
# native leg additionally writes the BMP artifact (must exist and match the
# binary-declared byte count) and pins its hex payload length against that
# count. Leg outputs land in files under $WORK (the ~750 KB hex payload would
# SIGPIPE-noise the greps through a command-substitution pipe).
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building gltf.demo ..."
blood build gltf.demo.main --dev -o "$WORK/gltf-demo"

"$WORK/gltf-demo" "$WORK" > "$WORK/native.out"
grep -v "^\[gd\] hex" "$WORK/native.out" || true
grep -q "\[gd\] checks green" "$WORK/native.out" || { echo "FAIL: gltf-demo checks not green"; exit 1; }
grep -q "\[gd\] bmp=written" "$WORK/native.out" || { echo "FAIL: BMP export missing"; exit 1; }
grep -q "\[gd\] import-ok=true nodes=4/4 meshes=3/3 mats=2/2" "$WORK/native.out" || { echo "FAIL: import shape witness"; exit 1; }
grep -q "\[gd\] apex-found=true" "$WORK/native.out" || { echo "FAIL: apex world-position witness"; exit 1; }
grep -q "\[gd\] apex-ink=true mirror-clear=true" "$WORK/native.out" || { echo "FAIL: apex orientation pixels"; exit 1; }
grep -q "\[gd\] bright-dark=true" "$WORK/native.out" || { echo "FAIL: normal-direction shading pair"; exit 1; }
grep -q "\[gd\] red-green=true" "$WORK/native.out" || { echo "FAIL: UV-routed color regions"; exit 1; }
grep -q "ink-ok=true" "$WORK/native.out" || { echo "FAIL: ink presence"; exit 1; }
grep -q "\[gd\] determinism=true" "$WORK/native.out" || { echo "FAIL: import determinism"; exit 1; }
grep -q "\[gd\] bmp-determinism=true" "$WORK/native.out" || { echo "FAIL: BMP byte determinism"; exit 1; }
test -s "$WORK/gltf_demo.bmp" || { echo "FAIL: gltf_demo.bmp missing"; exit 1; }
NB=$(sed -n 's/^\[gd\] bmp-bytes=\([0-9]*\).*$/\1/p' "$WORK/native.out")
[ -n "$NB" ] || { echo "FAIL: native bmp-bytes line missing"; exit 1; }
FS=$(wc -c < "$WORK/gltf_demo.bmp" | tr -d ' ')
[ "$FS" = "$NB" ] || { echo "FAIL: bmp file size $FS != declared $NB"; exit 1; }

# wasip1 dual-build leg (skin-demo template): the import+render pipeline is
# timing-free and host-free - no std.perf/clock, no filesystem, no argv - and
# the gltf.demo.wasi.main entry links no std.sys.Fs/Env symbols at all (the
# wasip1 libc lacks the openat/unlinkat family, R74), so the minimal WASI shim
# runner (scripts/run-wasm.js, fd_write + proc_exit only) can execute it.
echo "building gltf.demo (wasm32-wasip1) ..."
blood build gltf.demo.wasi.main --target wasm32-wasip1 -o "$WORK/gltf.wasm"
node scripts/run-wasm.js "$WORK/gltf.wasm" > "$WORK/wasi.out"
grep -v "^\[gd\] hex" "$WORK/wasi.out" || true
grep -q "\[gd\] checks green" "$WORK/wasi.out" || { echo "FAIL: wasip1 leg not green"; exit 1; }
grep -q "\[gd\] bmp=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory leg marker missing"; exit 1; }
grep -q "\[gd\] import-ok=true nodes=4/4 meshes=3/3 mats=2/2" "$WORK/wasi.out" || { echo "FAIL: wasip1 import shape"; exit 1; }
grep -q "\[gd\] apex-found=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 apex witness"; exit 1; }
grep -q "\[gd\] apex-ink=true mirror-clear=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 orientation pixels"; exit 1; }
grep -q "\[gd\] bright-dark=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 shading pair"; exit 1; }
grep -q "\[gd\] red-green=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 color regions"; exit 1; }
grep -q "\[gd\] determinism=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 determinism"; exit 1; }
grep -q "\[gd\] bmp-determinism=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 BMP determinism"; exit 1; }

# Cross-leg byte identity: extract each leg's raw hex payload and compare
# literally (a one-byte divergence anywhere fails loudly). Also pin the
# native hex payload length against the binary-declared BMP byte count -
# truncation or encoder drift fails even if both legs drifted together.
NHEX=$(sed -n "s/^\[gd\] hex=\(.*\)$/\1/p" "$WORK/native.out")
WHEX=$(sed -n "s/^\[gd\] hex=\(.*\)$/\1/p" "$WORK/wasi.out")
[ -n "$NHEX" ] || { echo "FAIL: native hex payload missing"; exit 1; }
[ -n "$WHEX" ] || { echo "FAIL: wasip1 hex payload missing"; exit 1; }
[ "$NHEX" = "$WHEX" ] || { echo "FAIL: BMP bytes diverge across legs"; exit 1; }
[ "${#NHEX}" = "$((NB * 2))" ] || { echo "FAIL: hex payload length != 2x declared bmp-bytes"; exit 1; }

echo "gltf-demo check: native + wasip1 all green (BMP byte identity across legs)"