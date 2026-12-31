#!/bin/sh
# Headless contract check for the cjk-demo consumer showcase: builds twice
# (native + wasip1 dual, skin-demo precedent) and requires the in-binary
# assertions (i18n zh-locale flow with fallback semantics, per-band ink
# censuses proving both the ASCII 5x7 path and the CJK 16x16 path render,
# GPU emit quad smoke, element-wise double-render determinism, BMP header
# structure) PLUS the cross-leg byte-identity contract: both legs emit the raw
# BMP bytes as a hex line ([cjk] hex0), and this script compares those
# payloads literally - byte identity across targets with no hash fold in the
# equality claim. The native leg additionally writes the BMP artifact (file
# must exist and match the binary-declared byte count exactly) and pins its
# hex payload length against it. Leg outputs land in files under $WORK (the
# ~259 KB hex payload through a command-substitution pipe would SIGPIPE-noise
# the greps). Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building cjk.demo ..."
blood build cjk.demo.main --dev -o "$WORK/cjk-demo"

"$WORK/cjk-demo" "$WORK" > "$WORK/native.out"
grep -v "^\[cjk\] hex" "$WORK/native.out" || true
grep -q "\[cjk\] checks green" "$WORK/native.out" || { echo "FAIL: cjk-demo checks not green"; exit 1; }
grep -q "\[cjk\] bmp=written" "$WORK/native.out" || { echo "FAIL: BMP export missing"; exit 1; }
grep -q "\[cjk\] i18n=true emit-ok=true" "$WORK/native.out" || { echo "FAIL: i18n/emit check failed"; exit 1; }
grep -q "\[cjk\] determinism=true bmp-determinism=true bmp-structure=true" "$WORK/native.out" || { echo "FAIL: determinism/BMP-structure check failed"; exit 1; }
# Per-band ink censuses: every band must carry a nonzero population (the
# greppable line is "ink title=N sub-ascii=N sub-cjk=N body=N").
INKLINE=$(sed -n 's/^\[cjk\] ink \(.*\)$/\1/p' "$WORK/native.out")
[ -n "$INKLINE" ] || { echo "FAIL: ink census line missing"; exit 1; }
for band in title sub-ascii sub-cjk body; do
  N=$(echo "$INKLINE" | sed -n "s/.*$band=\([0-9]*\).*/\1/p")
  [ -n "$N" ] && [ "$N" -gt 0 ] || { echo "FAIL: ink band $band not positive ($N)"; exit 1; }
done
test -s "$WORK/cjk_demo.bmp" || { echo "FAIL: cjk_demo.bmp missing"; exit 1; }
NB=$(sed -n 's/^\[cjk\] bmp-bytes=\([0-9]*\)$/\1/p' "$WORK/native.out")
[ -n "$NB" ] || { echo "FAIL: native bmp-bytes line missing"; exit 1; }
FSZ=$(wc -c < "$WORK/cjk_demo.bmp" | tr -d ' ')
[ "$FSZ" = "$NB" ] || { echo "FAIL: bmp file size $FSZ != declared $NB"; exit 1; }
H0=$(sed -n 's/^\[cjk\] hex0=\(.*\)$/\1/p' "$WORK/native.out")
[ -n "$H0" ] || { echo "FAIL: native hex0 payload missing"; exit 1; }
[ "${#H0}" = "$((NB * 2))" ] || { echo "FAIL: hex0 payload length != 2x declared bmp-bytes"; exit 1; }

# wasip1 dual-build leg (skin-demo template): the generation pipeline is
# timing-free and host-free - no std.perf/clock, no filesystem, no argv - and
# the cjk.demo.wasi.main entry links no std.sys.Fs/Env symbols at all (the
# wasip1 libc lacks the openat/unlinkat family), so the minimal WASI shim
# runner (scripts/run-wasm.js, fd_write + proc_exit only) can execute it.
echo "building cjk.demo (wasm32-wasip1) ..."
blood build cjk.demo.wasi.main --target wasm32-wasip1 -o "$WORK/cjk.wasm"
node scripts/run-wasm.js "$WORK/cjk.wasm" > "$WORK/wasi.out"
grep -v "^\[cjk\] hex" "$WORK/wasi.out" || true
grep -q "\[cjk\] checks green" "$WORK/wasi.out" || { echo "FAIL: wasip1 leg not green"; exit 1; }
grep -q "\[cjk\] bmp=memory" "$WORK/wasi.out" || { echo "FAIL: wasip1 in-memory leg marker missing"; exit 1; }
grep -q "\[cjk\] determinism=true bmp-determinism=true bmp-structure=true" "$WORK/wasi.out" || { echo "FAIL: wasip1 determinism/BMP-structure check failed"; exit 1; }

# Cross-leg byte identity: extract each leg's raw hex payload and compare
# literally (a one-byte divergence anywhere fails loudly).
NHEX=$(sed -n 's/^\[cjk\] hex0=\(.*\)$/\1/p' "$WORK/native.out")
WHEX=$(sed -n 's/^\[cjk\] hex0=\(.*\)$/\1/p' "$WORK/wasi.out")
[ -n "$WHEX" ] || { echo "FAIL: wasip1 hex0 payload missing"; exit 1; }
[ "$NHEX" = "$WHEX" ] || { echo "FAIL: hex0 bytes diverge across legs"; exit 1; }

echo "cjk-demo check: native + wasip1 all green (BMP byte identity across legs)"