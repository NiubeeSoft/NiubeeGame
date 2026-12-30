#!/bin/sh
# Headless contract check for the asm-demo: the first legitimate consumer
# proving the anim_state_machine cluster (asm_new / asm_add_state /
# asm_add_transition / asm_play / asm_current / asm_step / asm_blend_weight)
# end to end - the §13.4 registry lists asm_* as flagged probe+tests-only
# (consumers today: runtime tests + the wasm-probe smoke only). Builds once
# (native + wasip1 dual) and requires the in-binary contract - a scripted
# 15-tick enemy state-flow (idle->patrol->chase->attack) pinned element-wise
# against hand-computed per-tick (state, clip-frame, fired-destination)
# series mirroring the kernel's insertion-order/priority tie-breaks, a
# condition-semantics ladder pinning slot isolation, one-scalar-alone fires,
# both-true earliest-insertion tie resolution and priority-beats-order, an
# entry/exit side-effect pin (exact firing ticks, destination-clip restart,
# crossfade record + blend-weight ramp - the kernel exposes no callback/
# event/counter hook surface, so these observable effects are the hooks
# scope), loud guard refusals (duplicate id, missing endpoints, unstarted
# step, clip-less current, unknown condition kind, param_idx >= 64, state
# and transition capacity caps) plus a valid contrast, and a double-run
# identity over every recorded series. The demo is timing-free (no clock,
# no std.perf; every float dyadic), so it must stay runnable under wasip1
# exactly like natively. Exits non-zero on mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building asm.demo ..."
blood build asm.demo.main --dev -o "$WORK/asm-demo"

OUT=$("$WORK/asm-demo")
echo "$OUT"
echo "$OUT" | grep -q "\[asmdemo\] checks green" || { echo "FAIL: asm-demo checks not green"; exit 1; }
echo "$OUT" | grep -q "\[asmdemo\] seq=1 cond=1 hooks=1 guards=1 dual=true" || { echo "FAIL: asm-demo stage flags broken"; exit 1; }

echo "building asm.demo (wasm32-wasip1) ..."
blood build asm.demo.main --target wasm32-wasip1 -o "$WORK/asm.wasm"
WOUT=$(node scripts/run-wasm.js "$WORK/asm.wasm")
# Byte-identity claim (nav-demo N-4 precedent): the wasip1 run must be
# byte-identical to the native one, not merely structurally similar; any
# lane-divergent float format or extra diagnostic line fails loudly here.
[ "$WOUT" = "$OUT" ] || { echo "FAIL: wasip1 output diverged from native"; exit 1; }
echo "$WOUT"
echo "$WOUT" | grep -q "\[asmdemo\] checks green" || { echo "FAIL: wasip1 leg not green"; exit 1; }
echo "$WOUT" | grep -q "\[asmdemo\] seq=1 cond=1 hooks=1 guards=1 dual=true" || { echo "FAIL: wasip1 stage flags broken"; exit 1; }

echo "asm-demo check: native + wasip1 all green"