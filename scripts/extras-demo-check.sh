#!/bin/sh
# Headless contract check for the extras-demo: the first legitimate consumer
# proving the engine-extras group-query (grp_*), deferred-queue (defq_*) and
# timer (timer_*) families of runtime/engine_extras.blood end to end - the
# §13.4 orphan-lane endgame trio whose only external surface until now was the
# wasm-probe gate. Pins: intern dedup + insertion-order member walks + both
# capacity refusal forms (None at GRP_MAX_GROUPS, false at GRP_MAX_MEMBERS);
# pre-drain pending visibility, drain-into-pre-filled-batch append semantics,
# field-exact FIFO delivery order, empty-drain no-op, and the 65th-schedule
# refusal at DEFQ_MAX_PENDING; hand-computed one-shot expiry at tick 4 with
# the observed tl series, repeating fires [2,4,6], the inclusive <= boundary
# pair (exact-zero arrival AND overshoot), not-running/stop/start/zero-duration
# pins and the consumer-clear flag lifecycle; and the engine-intended
# cross-family loop (timer fires -> deferred schedule -> safe-point drain ->
# group routing) pinned element-wise against the hand-traced delivery sequence
# [(2,7,500),(2,8,501),(4,9,501),(6,8,501)] with the tick-7 item still pending
# at scenario end - all over a 100-entry integer observation vector with
# double-run identity. No wall clock, no std.perf, so it must stay runnable
# under wasip1 exactly like natively. Builds once (native + wasip1 dual) and
# requires the in-binary contract; exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building extras.demo ..."
blood build extras.demo.main --dev -o "$WORK/extras-demo"

OUT=$("$WORK/extras-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[extrasdemo\] checks green" || { echo "FAIL: extras-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[extrasdemo\] grp=1 defq=1 timer=1 compose=1 dual=true" || { echo "FAIL: extras-demo stage flags broken"; exit 1; }

echo "building extras.demo (wasm32-wasip1) ..."
blood build extras.demo.main --target wasm32-wasip1 -o "$WORK/extras.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/extras.wasm")
# Byte-identity per the quat-demo N-4 precedent: the wasip1 run must be
# byte-identical to the native one, not merely structurally similar; any
# lane-divergent formatting or extra diagnostic line fails loudly.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[extrasdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[extrasdemo\] grp=1 defq=1 timer=1 compose=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "extras-demo check: native + wasip1 all green"