#!/bin/sh
# Headless contract check for the signal-demo: the first legitimate consumer
# proving runtime/signal_bus.blood end to end beyond its own test file and the
# wasm-probe smoke touch - FIFO delivery order (pop sequence == emit sequence
# element-wise on interleaved ids, the documented :40-51 guarantee), payload
# fidelity (id/a/b/c delivered intact per event, exact binary-fraction probes),
# the listener-disconnect pin mapped onto the real kernel (demo-side
# dispatch-by-id routing per the :4-7 header contract; a detached listener's
# later events are still popped - pop is head-only, :41-51 - but no longer
# routed, while others keep receiving), and the safe no-op pins (empty-bus
# pop/peek .None, unconnected-id peek .None, cap-256 deterministic backpressure
# refusal with byte-stable state, clear-to-zero). The reentry pin is
# deliberately absent: the kernel is a passive queue with no handler callbacks,
# so there are no deferred-drain/reentrant semantics to pin (documented in
# main.blood's header). No wall clock, no std.perf, so it must stay runnable
# under wasip1 exactly like natively. Builds once (native + wasip1 dual) and
# requires the in-binary contract; exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building sig.demo ..."
blood build sig.demo.main --dev -o "$WORK/sig-demo"

OUT=$("$WORK/sig-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[sigdemo\] checks green" || { echo "FAIL: signal-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[sigdemo\] order=1 payload=1 disconnect=1 noop=1 dual=true" || { echo "FAIL: signal-demo stage flags broken"; exit 1; }

echo "building sig.demo (wasm32-wasip1) ..."
blood build sig.demo.main --target wasm32-wasip1 -o "$WORK/sig.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/sig.wasm")
# Byte-identity claim (quat-demo N-4 precedent): the wasip1 run must be
# byte-identical to the native one, not merely structurally similar; a
# lane-divergent float format or extra diagnostic line now fails loudly
# instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[sigdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[sigdemo\] order=1 payload=1 disconnect=1 noop=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "signal-demo check: native + wasip1 all green"