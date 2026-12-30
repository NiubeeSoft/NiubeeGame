#!/bin/sh
# Headless contract check for the perf-demo showcase: builds once and requires
# the in-binary profiler contract - monotonic clock reads, exact chunk counts on
# all six measured phases (sim, render, bt, audio, save, tilestream), positive
# averages, maxima at or above averages, seeded-workload determinism probes on
# the three added phases, and a double-run workload fingerprint identity.
# Timing VALUES are printed for humans and deliberately not gated (CI asserts
# structure; the clock is the variable part, the workload the deterministic one).
#
# SINGLE LEG by design - no wasip1 leg: every phase gate depends on REAL clock
# samples from std.perf.now_ns, and the wasip1 intrinsic stubs the clock to
# zero, which would fail avg_gt0 closed on every phase. Unlike the timing-free
# demos (audio-demo, rng-demo), perf-demo cannot be wasip1-safe; the native leg
# is its intended contract surface. Exits non-zero on mismatch.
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
echo "$OUT" | grep -q "\[perf\] audio chunks=200 avg_gt0=1 max_ge_avg=1" || { echo "FAIL: audio phase contract broken"; exit 1; }
echo "$OUT" | grep -q "\[perf\] save chunks=200 avg_gt0=1 max_ge_avg=1" || { echo "FAIL: save phase contract broken"; exit 1; }
echo "$OUT" | grep -q "\[perf\] tilestream chunks=200 avg_gt0=1 max_ge_avg=1" || { echo "FAIL: tilestream phase contract broken"; exit 1; }
echo "$OUT" | grep -q "\[perf\] det audio=1 save=1 tile=1" || { echo "FAIL: new-workload determinism probe failed"; exit 1; }
echo "$OUT" | grep -q "\[perf\] dual=true" || { echo "FAIL: workload double-run identity failed"; exit 1; }

echo "perf-demo check: all phases green"
