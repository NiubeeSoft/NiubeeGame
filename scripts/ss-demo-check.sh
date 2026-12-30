#!/bin/sh
# Headless contract check for the ss-demo showcase: builds twice (native +
# wasip1 dual, rng-demo precedent) and requires the in-binary state-sync
# contract - the clean channel interpolates throughout with exact hits on
# cadence and zero extrapolation, the lossy channel observes extrapolation
# across the gap tail and converges exactly once the late snapshot lands,
# snap-to-authority healing reproduces the authority fingerprint, and the
# lossy schedule double-runs identically. Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building ss.demo ..."
blood build ss.demo.main --dev -o "$WORK/ss-demo"

OUT=$("$WORK/ss-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[ss\] checks green" || { echo "FAIL: ss-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[ss\] clean interp=[1-9]" || { echo "FAIL: clean phase never interpolated"; exit 1; }
echo "$OUT" | grep -q "\[ss\] clean .* exact=[1-9]" || { echo "FAIL: clean phase had no exact hits"; exit 1; }
echo "$OUT" | grep -q "\[ss\] clean .* extrap=0 " || { echo "FAIL: clean phase extrapolated"; exit 1; }
echo "$OUT" | grep -q "\[ss\] clean .* heal=1" || { echo "FAIL: clean heal failed"; exit 1; }
echo "$OUT" | grep -q "\[ss\] loss .* extrap=[1-9]" || { echo "FAIL: loss phase never extrapolated"; exit 1; }
echo "$OUT" | grep -q "\[ss\] loss .* exact=[1-9]" || { echo "FAIL: loss phase never converged exactly"; exit 1; }
echo "$OUT" | grep -q "\[ss\] loss .* heal=1" || { echo "FAIL: loss heal failed"; exit 1; }
echo "$OUT" | grep -q "\[ss\] dual=true" || { echo "FAIL: double-run identity failed"; exit 1; }

# wasip1 dual-build leg (rng-demo template): the state-sync contract is
# timing-free and host-free - no std.perf/clock, no filesystem, no argv -
# and the no-arg run is byte-identical to the native one, so the SAME
# stdout contract lines must hold under wasm32-wasip1 via the minimal WASI
# shim runner (scripts/run-wasm.js imports only fd_write + proc_exit).
echo "building ss.demo (wasm32-wasip1) ..."
blood build ss.demo.main --target wasm32-wasip1 -o "$WORK/ss.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/ss.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[ss\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] clean interp=[1-9]" || { echo "FAIL: wasip1 clean phase never interpolated"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] clean .* exact=[1-9]" || { echo "FAIL: wasip1 clean phase had no exact hits"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] clean .* extrap=0 " || { echo "FAIL: wasip1 clean phase extrapolated"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] clean .* heal=1" || { echo "FAIL: wasip1 clean heal failed"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] loss .* extrap=[1-9]" || { echo "FAIL: wasip1 loss phase never extrapolated"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] loss .* exact=[1-9]" || { echo "FAIL: wasip1 loss phase never converged exactly"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] loss .* heal=1" || { echo "FAIL: wasip1 loss heal failed"; exit 1; }
echo "$WOUT" | grep -q "\[ss\] dual=true" || { echo "FAIL: wasip1 double-run identity failed"; exit 1; }

echo "ss-demo check: native + wasip1 all green"
