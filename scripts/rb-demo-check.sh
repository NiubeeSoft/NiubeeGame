#!/bin/sh
# Headless contract check for the rb-demo showcase: builds once and requires the
# in-binary rollback-prediction contract - both peers converge to the reference
# fingerprint in the clean phase and under loss injection, the lost tick's word
# triggers a heal originating at it, rollbacks fire on both peers, and the lossy
# schedule double-runs identically. Exits non-zero on any mismatch.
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

echo "rb-demo check: all phases green"