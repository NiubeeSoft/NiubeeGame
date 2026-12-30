#!/bin/sh
# Headless contract check for the rb-demo showcase: builds twice (native +
# wasip1 dual, rng-demo precedent) and requires the in-binary
# rollback-prediction contract - both peers converge to the reference
# fingerprint in the clean phase and under loss injection, the lost tick's
# word triggers a heal originating at it, rollbacks fire on both peers, and
# the lossy schedule double-runs identically. Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building rb.demo ..."
blood build rb.demo.main --dev -o "$WORK/rb-demo"

OUT=$("$WORK/rb-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[rb\] checks green" || { echo "FAIL: rb-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[rb\] clean fp=true" || { echo "FAIL: clean-phase convergence failed"; exit 1; }
echo "$OUT" | grep -q "\[rb\] loss fp=true" || { echo "FAIL: loss-phase convergence failed"; exit 1; }
echo "$OUT" | grep -q "\[rb\] loss .* late_heals=[1-9]" || { echo "FAIL: lost-tick heal missing"; exit 1; }
echo "$OUT" | grep -q "\[rb\] clean .* rolls_a=[1-9]" || { echo "FAIL: peer A never rolled back"; exit 1; }
echo "$OUT" | grep -q "\[rb\] clean .* rolls_b=[1-9]" || { echo "FAIL: peer B never rolled back"; exit 1; }
echo "$OUT" | grep -q "\[rb\] dual=true" || { echo "FAIL: double-run identity failed"; exit 1; }

# wasip1 dual-build leg (rng-demo template): the rollback-prediction contract
# is timing-free and host-free - no std.perf/clock, no filesystem, no argv -
# and the no-arg run is byte-identical to the native one, so the SAME stdout
# contract lines must hold under wasm32-wasip1 via the minimal WASI shim
# runner (scripts/run-wasm.js imports only fd_write + proc_exit).
echo "building rb.demo (wasm32-wasip1) ..."
blood build rb.demo.main --target wasm32-wasip1 -o "$WORK/rb.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/rb.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[rb\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[rb\] clean fp=true" || { echo "FAIL: wasip1 clean-phase convergence failed"; exit 1; }
echo "$WOUT" | grep -q "\[rb\] loss fp=true" || { echo "FAIL: wasip1 loss-phase convergence failed"; exit 1; }
echo "$WOUT" | grep -q "\[rb\] loss .* late_heals=[1-9]" || { echo "FAIL: wasip1 lost-tick heal missing"; exit 1; }
echo "$WOUT" | grep -q "\[rb\] clean .* rolls_a=[1-9]" || { echo "FAIL: wasip1 peer A never rolled back"; exit 1; }
echo "$WOUT" | grep -q "\[rb\] clean .* rolls_b=[1-9]" || { echo "FAIL: wasip1 peer B never rolled back"; exit 1; }
echo "$WOUT" | grep -q "\[rb\] dual=true" || { echo "FAIL: wasip1 double-run identity failed"; exit 1; }

echo "rb-demo check: native + wasip1 all green"
