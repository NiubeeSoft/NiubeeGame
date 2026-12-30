#!/bin/sh
# Headless contract check for the bt-demo hot-swap director: builds once, generates the
# tree fixtures through the demo's own save path (hand-written tree JSON would pin
# fixtures to encoder formatting details), then sequences valid / malformed / tampered /
# v2 / twice phases around separate runs and asserts the SWAPPED / REFUSED / QUIET event
# contract PLUS the behavioral claims: the swap changes the fired tags (decision logic
# hot-swapped live) and an in-run refusal preserves the live tree (refuseseq mode).
# Exits non-zero on any mismatch.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "building bt.demo ..."
blood build bt.demo.main --dev -o "$WORK/bt-demo"

# Fixtures from the demo itself through the real save/load path.
"$WORK/bt-demo" genfix "$WORK"
echo "genfix done"

# Phase 1: valid v1 -> swap, behavior A (tag 101) live.
cp "$WORK/tree_v1.bt" "$WORK/tree.bt"
OUT=$("$WORK/bt-demo" once "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[bd\] tree event=SWAPPED fired=101" || { echo "FAIL: phase1 expected SWAPPED fired=101"; exit 1; }

# Phase 2: malformed overwrite -> refusal (fresh process: the live tree starts empty).
printf '%s' '{broken' > "$WORK/tree.bt"
OUT=$("$WORK/bt-demo" once "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[bd\] tree event=REFUSED" || { echo "FAIL: phase2 expected REFUSED"; exit 1; }

# Phase 3: tampered save (valid structure, bumped checksum) -> refusal too.
cp "$WORK/tree_tampered.bt" "$WORK/tree.bt"
OUT=$("$WORK/bt-demo" once "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[bd\] tree event=REFUSED" || { echo "FAIL: phase3 expected REFUSED"; exit 1; }

# Phase 4: valid v2 -> swap with CHANGED behavior (the headline: decision logic
# hot-swapped live, fired tags move from 101 to 202).
cp "$WORK/tree_v2.bt" "$WORK/tree.bt"
OUT=$("$WORK/bt-demo" once "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[bd\] tree event=SWAPPED fired=202" || { echo "FAIL: phase4 expected SWAPPED fired=202"; exit 1; }

# Phase 5: twice mode on v2 -> swap then quiet on the unchanged second poll.
OUT=$("$WORK/bt-demo" twice "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[bd\] tree event=SWAPPED fired=202" || { echo "FAIL: phase5 expected SWAPPED"; exit 1; }
echo "$OUT" | grep -q "\[bd\] tree event=QUIET fired=202" || { echo "FAIL: phase5 expected QUIET"; exit 1; }

# Phase 6: in-run refusal preservation - poll v1, overwrite with malformed text INSIDE
# the run, poll again: the size difference guarantees a distinct stamp without timing
# dependence, the load refuses, and the live tree must survive untouched (fired stays
# 101 on the refusal line).
cp "$WORK/tree_v1.bt" "$WORK/tree.bt"
OUT=$("$WORK/bt-demo" refuseseq "$WORK")
echo "$OUT"
echo "$OUT" | grep -q "\[bd\] tree event=SWAPPED fired=101" || { echo "FAIL: phase6 expected first SWAPPED fired=101"; exit 1; }
echo "$OUT" | grep -q "\[bd\] tree event=REFUSED fired=101" || { echo "FAIL: phase6 expected REFUSED fired=101 (preservation)"; exit 1; }

echo "bt-demo check: all phases green"