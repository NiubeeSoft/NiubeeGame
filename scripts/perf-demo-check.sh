#!/bin/sh
# Headless contract check for the perf-demo showcase: builds once and requires
# the in-binary profiler contract - monotonic clock reads, exact chunk counts on
# all three measured phases, positive averages, maxima at or above averages, and
# a double-run workload fingerprint identity. Timing VALUES are printed for
# humans and deliberately not gated (CI asserts structure; the clock is the
# variable part, the workload the deterministic one). Exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building perf.demo ..."
blood build perf.demo.main --dev -o "$WORK/perf-demo"

OUT=$("$WORK/perf-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[perf\] checks green" || { echo "FAIL: perf-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[perf\] mono=1" || { echo "FAIL: clock not monotonic/non-zero"; exit 1; }
echo "$OUT" | grep -q "\[perf\] sim chunks=200 avg_gt0=1 max_ge_avg=1" || { echo "FAIL: sim phase contract broken"; exit 1; }
echo "$OUT" | grep -q "\[perf\] render chunks=200 avg_gt0=1 max_ge_avg=1" || { echo "FAIL: render phase contract broken"; exit 1; }
echo "$OUT" | grep -q "\[perf\] bt chunks=200 avg_gt0=1 max_ge_avg=1" || { echo "FAIL: bt phase contract broken"; exit 1; }
echo "$OUT" | grep -q "\[perf\] dual=true" || { echo "FAIL: workload double-run identity failed"; exit 1; }

echo "perf-demo check: all phases green"