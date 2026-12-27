#!/bin/sh
# Full-stack verification for NiubeeGame.
#
# Runs the core gates in one shot and prints a PASS/FAIL summary:
#   - blood check / blood test        (static analysis + unit/integration tests)
#   - build wasm-web                  (the Android/iOS browser module compiles)
#   - CDP browser test                (the web game is driven in headless Chromium)
#   - win-demo compile                (the GPU demo builds; Windows is built by CI)
#
# Intended as a local pre-commit / pre-test sanity check. CI already runs
# equivalent jobs (test / wasm / bench / build-win), so this is a convenience,
# not a CI replacement.
#
# Requirements: the Blood toolchain (~/.blood/bin) and, for the browser test,
# Node.js and a headless Chromium (Playwright's chrome-headless-shell or $CHROME).
#
# Usage: sh scripts/verify-all.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export PATH="$HOME/.blood/bin:$PATH"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"

# Locate node (it is not always on PATH).
NODE=$(command -v node 2>/dev/null || true)
if [ -z "$NODE" ]; then
    for c in "$HOME/.local/opt/node/bin/node" /usr/local/bin/node /opt/homebrew/bin/node; do
        if [ -x "$c" ]; then NODE="$c"; break; fi
    done
fi

PASS=0
FAIL=0
LOG=/tmp/niubee-verify.$$.log

run() {
    name=$1
    shift
    if "$@" > "$LOG" 2>&1; then
        echo "PASS  $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL  $name"
        FAIL=$((FAIL + 1))
        tail -6 "$LOG" | sed 's/^/      | /'
    fi
}

run "blood check"       blood check
run "blood test"        blood test

if [ -n "$NODE" ]; then
    run "build wasm-web"     sh scripts/build-web.sh
    run "CDP browser test"   "$NODE" scripts/webgame_cdp_test.js
    run "web stress test"    "$NODE" scripts/webgame_stress_test.js
    run "mobile emulation"   "$NODE" scripts/webgame_mobile_test.js
else
    echo "SKIP  browser tests (node not found)"
fi

run "win-demo compile"  blood build win.demo.main --dev -o /tmp/niubee-verify-wd

rm -f "$LOG"
echo ""
echo "verify-all: $PASS passed, $FAIL failed"
if [ "$FAIL" -ne 0 ]; then exit 1; fi