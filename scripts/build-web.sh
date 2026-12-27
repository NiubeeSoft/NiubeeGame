#!/bin/sh
# Build the NiubeeGame wasm-web module next to index.html so the browser harness
# can load it, then print how to serve it.
set -eu
cd "$(dirname "$0")/.."
blood build wasm.web --target wasm32-unknown-unknown --emit cdylib -o experiments/wasm-web/web.wasm
echo "built experiments/wasm-web/web.wasm"
echo "serve with:  cd experiments/wasm-web && python3 -m http.server 8080"
echo "then open:   http://localhost:8080/"