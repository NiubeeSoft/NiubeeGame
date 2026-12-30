#!/bin/sh
# Build the NiubeeGame net-demo lockstep module next to index.html so the two-tab demo
# page can load it, then print how to serve it.
set -eu
cd "$(dirname "$0")/.."
blood build net.demo --target wasm32-unknown-unknown --emit cdylib -o experiments/net-demo/net.wasm
echo "built experiments/net-demo/net.wasm"
echo "serve with:  cd experiments/net-demo && python3 -m http.server 8081"
echo "then open:   http://localhost:8081/ (two tabs mirror the match)"
