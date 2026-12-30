#!/bin/sh
# Headless contract check for the resource-demo: the first legitimate consumer
# proving the resource registry (runtime/resource.blood, §13.4 probe+tests-only
# orphan) end to end - bottom-up dependency-graph registration with declared
# edges and the DFS-insertion-order transitive closure pin, cache-hit dedup,
# refcount-gated release with an exact two-holder sequence, the shared-base
# transitive unload sequence [scene, material, texture, atlas] with refusal
# pins while any dependent lives, and the idle-unload trigger driven five
# times over the reloaded graph (freed [1,1,1,1,0], held audio survives) -
# all over deterministic integer expectations with a double-run identity.
# No wall clock, no std.perf, so it must stay runnable under wasip1 exactly
# like natively. Builds once (native + wasip1 dual) and requires the
# in-binary contract; exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building res.demo ..."
blood build res.demo.main --dev -o "$WORK/res-demo"

OUT=$("$WORK/res-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[resdemo\] checks green" || { echo "FAIL: resource-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[resdemo\] load=1 refcount=1 transitive=1 idle=1 dual=true" || { echo "FAIL: resource-demo stage flags broken"; exit 1; }

echo "building res.demo (wasm32-wasip1) ..."
blood build res.demo.main --target wasm32-wasip1 -o "$WORK/res.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/res.wasm")
# Byte-identity enforcement (quat-demo-check.sh precedent): the wasip1 run
# must be byte-identical to the native one, not merely structurally similar.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[resdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[resdemo\] load=1 refcount=1 transitive=1 idle=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "resource-demo check: native + wasip1 all green"