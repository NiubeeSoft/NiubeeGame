#!/bin/sh
# Headless contract check for the session-demo showcase: builds twice (native +
# wasip1 dual, ss-demo precedent) and requires the in-binary session-lifecycle
# contract - three members join at staggered ticks and each anchors through the
# statesync history (six pinned catch-ups), one member departs and reconnects
# WITHIN the grace window (sync position retained) and catches up again, a
# second member departs and reconnects PAST the window (position dropped to the
# sentinel, fresh re-anchor), every refusal class fires (duplicate join, double
# leave, leave-of-non-member, reconnect-of-active, reconnect-of-never-joined),
# the final authoritative world's vec is pinned element-wise against an
# independently stepped reference, and the scenario double-runs identically.
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building session.demo ..."
blood build session.demo.main --dev -o "$WORK/session-demo"

OUT=$("$WORK/session-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[sessiondemo\] checks green" || { echo "FAIL: session-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[sessiondemo\] join=3 leave=2 reconnect=2 catchup=6 refuse=5" || { echo "FAIL: lifecycle stage counters mismatched"; exit 1; }
echo "$OUT" | grep -q "\[sessiondemo\] grace=1 stale=1 pins=6 finalpin=1" || { echo "FAIL: grace/stale/fidelity pins mismatched"; exit 1; }
echo "$OUT" | grep -q "\[sessiondemo\] dual=true" || { echo "FAIL: double-run identity failed"; exit 1; }

# wasip1 dual-build leg (ss-demo template): the session-lifecycle contract is
# timing-free and host-free - no std.perf/clock, no filesystem, no argv - and
# the no-arg run is byte-identical to the native one (all printed lanes are
# integer counters and booleans), so the SAME stdout contract lines must hold
# under wasm32-wasip1 via the minimal WASI shim runner (scripts/run-wasm.js
# imports only fd_write + proc_exit).
echo "building session.demo (wasm32-wasip1) ..."
blood build session.demo.main --target wasm32-wasip1 -o "$WORK/session.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/session.wasm")
# Byte-identity enforcement (the ss-demo N-4 re-survey discipline): the wasip1
# run must be byte-identical to the native one, not merely structurally
# similar; a lane-divergent float format or extra diagnostic line now fails
# loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[sessiondemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[sessiondemo\] join=3 leave=2 reconnect=2 catchup=6 refuse=5" || { echo "FAIL: wasip1 lifecycle stage counters mismatched"; exit 1; }
echo "$WOUT" | grep -q "\[sessiondemo\] grace=1 stale=1 pins=6 finalpin=1" || { echo "FAIL: wasip1 grace/stale/fidelity pins mismatched"; exit 1; }
echo "$WOUT" | grep -q "\[sessiondemo\] dual=true" || { echo "FAIL: wasip1 double-run identity failed"; exit 1; }

echo "session-demo check: native + wasip1 all green"