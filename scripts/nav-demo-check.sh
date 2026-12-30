#!/bin/sh
# Headless contract check for the nav-demo: the first legitimate consumer
# proving the NAV stack (pathfind_ / nm_ / nav_agent_ / flow_field) end to end
# - the largest remaining module-level orphan cluster (gap re-survey 7 §(d),
# §13.4 registry test-only entries). Builds once (native + wasip1 dual) and
# requires the in-binary contract - A* element-wise equality against a
# hand-computed literal route plus an independent BFS optimality cross-check
# and the documented failure forms, hand-computed navmesh routes (unit chain
# vs weighted bypass flip), a full-field element-wise flowfield match with
# hand-computed literals and the downhill gradient property, per-tick obstacle
# containment for three agents, arrival pins, a pinned detour event, area-
# filtered targeting, explicit pairwise separation plus repulsion-curvature
# avoidance pins, and a double-run trajectory identity. The demo is timing-free
# (no clock use), so it must stay runnable under wasip1 exactly like natively.
# Exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building nav.demo ..."
blood build nav.demo.main --dev -o "$WORK/nav-demo"

OUT=$("$WORK/nav-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[navdemo\] checks green" || { echo "FAIL: nav-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[navdemo\] path=1 mesh=1 flow=1 agents=1 avoid=1 arrive=1 dual=true" || { echo "FAIL: nav-demo stage flags broken"; exit 1; }

echo "building nav.demo (wasm32-wasip1) ..."
blood build nav.demo.main --target wasm32-wasip1 -o "$WORK/nav.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/nav.wasm")
# N-4 (re-survey 6): enforce the recorded byte-identity claim - the
# wasip1 run must be byte-identical to the native one, not merely
# structurally similar; a lane-divergent float format or extra
# diagnostic line now fails loudly instead of passing silently.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[navdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[navdemo\] path=1 mesh=1 flow=1 agents=1 avoid=1 arrive=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "nav-demo check: native + wasip1 all green"